@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:bodock_class/services/windows_desktop_shell_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BDK-R43-07: CloudNotesPanel auth generation & zero empty catch guard', () {
    test('cloud_notes_panel.dart has 0 empty catch blocks and verifies authGen across load & save', () {
      final src =
          File('lib/features/teacher/cloud_notes_panel.dart').readAsStringSync();
      final emptyCatch = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');
      expect(emptyCatch.allMatches(src), isEmpty);
      expect(src, contains('final loadAuthGen = widget.manager.classroomAuthGeneration;'));
      expect(
        src,
        contains('skipping local+RTDB save for stale auth session'),
      );
    });
  });

  group('BDK-R43-08: WindowsDesktopShellService.isSelfBodockShortcut & installer invariants', () {
    test('handles quoted paths, .url, arg-suffixed targetPath, and localized Korean names without false positives', () {
      expect(
        WindowsDesktopShellService.isSelfBodockShortcut(
          r'"C:\Programs\Bo-dock\Bo-dock.exe"',
        ),
        isTrue,
      );
      expect(
        WindowsDesktopShellService.isSelfBodockShortcut(
          r'C:\Users\Teacher\Desktop\Bo-dock.url',
        ),
        isTrue,
      );
      expect(
        WindowsDesktopShellService.isSelfBodockShortcut(
          r'C:\Users\Teacher\Desktop\Custom.lnk',
          targetPath: r'"%LOCALAPPDATA%\Programs\Bo-dock\Bo-dock.exe" --desktop-takeover',
        ),
        isTrue,
      );
      expect(
        WindowsDesktopShellService.isSelfBodockShortcut(
          r'C:\Users\Teacher\Desktop\보독.lnk',
        ),
        isTrue,
      );
      expect(
        WindowsDesktopShellService.isSelfBodockShortcut(
          r'C:\Users\Teacher\Desktop\보독 교실.lnk',
        ),
        isTrue,
      );

      // Must NOT false-positive on unrelated user shortcuts
      expect(
        WindowsDesktopShellService.isSelfBodockShortcut(
          r'C:\Users\bodock\Desktop\MyApp.lnk',
        ),
        isFalse,
      );
      expect(
        WindowsDesktopShellService.isSelfBodockShortcut(
          r'C:\Programs\BodockTools\Notes.lnk',
        ),
        isFalse,
      );
    });

    test('preserves functional Windows identifiers in Runner.rc and installers', () {
      final runnerRc = File('windows/runner/Runner.rc').readAsStringSync();
      expect(runnerRc, contains('VALUE "ProductName", "Bo-dock"'));
      expect(runnerRc, contains('VALUE "FileDescription", "Bodock"'));
      expect(runnerRc, contains('VALUE "OriginalFilename", "Bo-dock.exe"'));

      final installPs1 = File('../../hosting/install/install.ps1').readAsStringSync();
      expect(installPs1, matches(RegExp(r"InstallDir\s*=\s*'Bo-dock'")));
      expect(installPs1, contains("'Bo-dock.exe'"));
      expect(installPs1, contains('CloseMainWindow()'));

      final csInstaller = File('../../tools/installer/BoDockInstaller.cs').readAsStringSync();
      expect(csInstaller, contains('"Bo-dock.exe"'));
      expect(csInstaller, contains('swapStageDir'));
      expect(csInstaller, contains('CloseMainWindow()'));

      final macInstaller =
          File('../../tools/installer_macos/BoDockMacInstaller.swift').readAsStringSync();
      expect(macInstaller, contains('Bo-dock.app'));
      expect(macInstaller, contains('Thread.sleep(forTimeInterval: 0.1)'));
    });
  });
}
