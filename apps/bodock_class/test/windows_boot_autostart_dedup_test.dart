import 'dart:io';

import 'package:bodock_class/services/windows_desktop_shell_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeWindowsRunRegistry {
  _FakeWindowsRunRegistry([Map<String, String>? initialValues])
      : values = Map<String, String>.from(initialValues ?? const {});

  final Map<String, String> values;
  final List<List<String>> invocations = <List<String>>[];

  Future<ProcessResult> run(String executable, List<String> arguments) async {
    invocations.add(<String>[executable, ...arguments]);
    if (executable != 'reg' || arguments.isEmpty) {
      return ProcessResult(0, 1, '', 'unsupported command');
    }

    final op = arguments[0];
    if (arguments.length < 4 ||
        arguments[1] != WindowsDesktopShellService.runRegKey ||
        arguments[2] != '/v') {
      return ProcessResult(0, 1, '', 'unexpected reg arguments');
    }
    final name = arguments[3];

    switch (op) {
      case 'query':
        if (values.containsKey(name)) {
          return ProcessResult(0, 0, '$name    REG_SZ    ${values[name]}', '');
        }
        return ProcessResult(
          0,
          1,
          '',
          'ERROR: The system was unable to find the specified registry key or value.',
        );
      case 'add':
        final dataIdx = arguments.indexOf('/d');
        if (dataIdx == -1 || dataIdx + 1 >= arguments.length) {
          return ProcessResult(0, 1, '', 'missing /d');
        }
        values[name] = arguments[dataIdx + 1];
        return ProcessResult(0, 0, 'The operation completed successfully.', '');
      case 'delete':
        if (values.remove(name) != null) {
          return ProcessResult(0, 0, 'The operation completed successfully.', '');
        }
        return ProcessResult(
          0,
          1,
          '',
          'ERROR: The system was unable to find the specified registry key or value.',
        );
      default:
        return ProcessResult(0, 1, '', 'unsupported op: $op');
    }
  }
}

void main() {
  const exePath = r'C:\Users\Teacher\AppData\Local\Programs\Bo-dock\launcher3_app.exe';
  const expectedCmd = '"$exePath" --desktop-takeover';

  group('WindowsDesktopShellService boot auto-start deduplication', () {
    test('cleans duplicate legacy BoDock entry when both exist (desiredEnabled: true)', () async {
      final reg = _FakeWindowsRunRegistry({
        WindowsDesktopShellService.runValueName: expectedCmd,
        'BoDock': '"$exePath"',
      });

      final result = await WindowsDesktopShellService.migrateLegacyAutoStart(
        desiredEnabled: true,
        commandRunner: reg.run,
        isWindowsOverride: true,
        executablePath: exePath,
      );

      expect(result.changed, isTrue);
      expect(result.cleanedLegacyNames, equals(['BoDock']));
      expect(result.wroteCanonical, isFalse);
      expect(result.removedCanonical, isFalse);
      expect(reg.values, equals({WindowsDesktopShellService.runValueName: expectedCmd}));
    });

    test('migrates legacy-only BoDock entry to canonical BoDockClass (desiredEnabled: null)', () async {
      final reg = _FakeWindowsRunRegistry({
        'BoDock': '"$exePath"',
      });

      final result = await WindowsDesktopShellService.migrateLegacyAutoStart(
        commandRunner: reg.run,
        isWindowsOverride: true,
        executablePath: exePath,
      );

      expect(result.changed, isTrue);
      expect(result.cleanedLegacyNames, equals(['BoDock']));
      expect(result.wroteCanonical, isTrue);
      expect(reg.values, equals({WindowsDesktopShellService.runValueName: expectedCmd}));
    });

    test('removes both canonical and legacy entries when desiredEnabled is false', () async {
      final reg = _FakeWindowsRunRegistry({
        WindowsDesktopShellService.runValueName: expectedCmd,
        'BoDock': '"$exePath"',
      });

      final result = await WindowsDesktopShellService.migrateLegacyAutoStart(
        desiredEnabled: false,
        commandRunner: reg.run,
        isWindowsOverride: true,
        executablePath: exePath,
      );

      expect(result.changed, isTrue);
      expect(result.removedCanonical, isTrue);
      expect(result.cleanedLegacyNames, equals(['BoDock']));
      expect(reg.values, isEmpty);
    });

    test('setBootAutoStart(true) writes only canonical key and removes legacy duplicate', () async {
      final reg = _FakeWindowsRunRegistry({
        'BoDock': '"$exePath"',
      });

      final ok = await WindowsDesktopShellService.setBootAutoStart(
        true,
        commandRunner: reg.run,
        isWindowsOverride: true,
        executablePath: exePath,
      );

      expect(ok, isTrue);
      expect(reg.values, equals({WindowsDesktopShellService.runValueName: expectedCmd}));
    });

    test('setBootAutoStart(false) removes canonical and legacy duplicate', () async {
      final reg = _FakeWindowsRunRegistry({
        WindowsDesktopShellService.runValueName: expectedCmd,
        'BoDock': '"$exePath"',
      });

      final ok = await WindowsDesktopShellService.setBootAutoStart(
        false,
        commandRunner: reg.run,
        isWindowsOverride: true,
        executablePath: exePath,
      );

      expect(ok, isTrue);
      expect(reg.values, isEmpty);
    });

    test('operations are idempotent across repeated calls', () async {
      final reg = _FakeWindowsRunRegistry({
        WindowsDesktopShellService.runValueName: expectedCmd,
        'BoDock': '"$exePath"',
      });

      final first = await WindowsDesktopShellService.migrateLegacyAutoStart(
        desiredEnabled: true,
        commandRunner: reg.run,
        isWindowsOverride: true,
        executablePath: exePath,
      );
      final second = await WindowsDesktopShellService.migrateLegacyAutoStart(
        desiredEnabled: true,
        commandRunner: reg.run,
        isWindowsOverride: true,
        executablePath: exePath,
      );

      expect(first.changed, isTrue);
      expect(second.changed, isFalse);
      expect(reg.values, equals({WindowsDesktopShellService.runValueName: expectedCmd}));

      expect(
        await WindowsDesktopShellService.setBootAutoStart(
          false,
          commandRunner: reg.run,
          isWindowsOverride: true,
          executablePath: exePath,
        ),
        isTrue,
      );
      expect(
        await WindowsDesktopShellService.setBootAutoStart(
          false,
          commandRunner: reg.run,
          isWindowsOverride: true,
          executablePath: exePath,
        ),
        isTrue,
      );
      expect(reg.values, isEmpty);
    });

    test('no-ops on non-Windows platforms', () async {
      final reg = _FakeWindowsRunRegistry({
        WindowsDesktopShellService.runValueName: expectedCmd,
        'BoDock': '"$exePath"',
      });

      final setOk = await WindowsDesktopShellService.setBootAutoStart(
        true,
        commandRunner: reg.run,
        isWindowsOverride: false,
        executablePath: exePath,
      );
      final migrated = await WindowsDesktopShellService.migrateLegacyAutoStart(
        desiredEnabled: true,
        commandRunner: reg.run,
        isWindowsOverride: false,
        executablePath: exePath,
      );

      expect(setOk, isFalse);
      expect(migrated.changed, isFalse);
      expect(reg.invocations, isEmpty);
    });

    test(
      'PR #178: updates stale BoDockClass pointing to old install path while deleting legacy BoDock',
      () async {
        const staleOldPath = r'C:\Users\jiwho\bd99\launcher3_app.exe';
        final reg = _FakeWindowsRunRegistry({
          WindowsDesktopShellService.runValueName:
              '"$staleOldPath" --desktop-takeover',
          'BoDock': '"$staleOldPath"',
        });

        final res = await WindowsDesktopShellService.migrateLegacyAutoStart(
          desiredEnabled: true,
          commandRunner: reg.run,
          isWindowsOverride: true,
          executablePath: exePath,
        );

        expect(res.wroteCanonical, isTrue);
        expect(res.cleanedLegacyNames, equals(['BoDock']));
        expect(
          reg.values,
          equals({WindowsDesktopShellService.runValueName: expectedCmd}),
        );

        // Second run is idempotent
        final second = await WindowsDesktopShellService.migrateLegacyAutoStart(
          desiredEnabled: true,
          commandRunner: reg.run,
          isWindowsOverride: true,
          executablePath: exePath,
        );
        expect(second.changed, isFalse);
      },
    );

    test(
      'PR #178: treats case/slash variants of current exe as canonical, but rewrites missing --desktop-takeover or stale desiredEnabled=null',
      () async {
        final variantReg = _FakeWindowsRunRegistry({
          WindowsDesktopShellService.runValueName:
              '"${exePath.replaceAll(r'\', '/').toLowerCase()}" --desktop-takeover',
        });
        final variantRes =
            await WindowsDesktopShellService.migrateLegacyAutoStart(
          desiredEnabled: true,
          commandRunner: variantReg.run,
          isWindowsOverride: true,
          executablePath: exePath,
        );
        expect(variantRes.wroteCanonical, isFalse);

        // Missing --desktop-takeover flag -> rewrites
        final noFlagReg = _FakeWindowsRunRegistry({
          WindowsDesktopShellService.runValueName: '"$exePath"',
        });
        final noFlagRes =
            await WindowsDesktopShellService.migrateLegacyAutoStart(
          desiredEnabled: true,
          commandRunner: noFlagReg.run,
          isWindowsOverride: true,
          executablePath: exePath,
        );
        expect(noFlagRes.wroteCanonical, isTrue);
        expect(
          noFlagReg.values[WindowsDesktopShellService.runValueName],
          equals(expectedCmd),
        );

        // desiredEnabled == null with stale BoDockClass -> updates to current exe
        final nullDesiredReg = _FakeWindowsRunRegistry({
          WindowsDesktopShellService.runValueName:
              r'"C:\Users\jiwho\bd99\launcher3_app.exe" --desktop-takeover',
        });
        final nullDesiredRes =
            await WindowsDesktopShellService.migrateLegacyAutoStart(
          desiredEnabled: null,
          commandRunner: nullDesiredReg.run,
          isWindowsOverride: true,
          executablePath: exePath,
        );
        expect(nullDesiredRes.wroteCanonical, isTrue);
        expect(
          nullDesiredReg.values[WindowsDesktopShellService.runValueName],
          equals(expectedCmd),
        );
      },
    );
  });
}
