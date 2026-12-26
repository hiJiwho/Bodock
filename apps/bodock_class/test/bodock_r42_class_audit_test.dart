@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:bodock_class/services/windows_desktop_shell_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BDK-R42-06/07: Class App CloudNotesPanel & Windows self-shortcut filter', () {
    test('cloud_notes_panel.dart has zero empty catch blocks and guards authGen', () {
      final file = File('lib/features/teacher/cloud_notes_panel.dart');
      expect(file.existsSync(), isTrue);
      final src = file.readAsStringSync();
      final emptyCatch = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');
      expect(
        emptyCatch.allMatches(src).length,
        0,
        reason: 'cloud_notes_panel.dart must not contain empty catch blocks',
      );
      expect(src, contains('classroomAuthGeneration'));
      expect(src, contains('_CloudNotesSaveSnapshot'));
    });

    test('WindowsDesktopShellService.isSelfBodockShortcut filters Bodock/Bo-dock variants', () {
      expect(
        WindowsDesktopShellService.isSelfBodockShortcut(
          r'C:\Users\Public\Desktop\Bo-dock.lnk',
        ),
        isTrue,
      );
      expect(
        WindowsDesktopShellService.isSelfBodockShortcut(
          r'C:\Users\Public\Desktop\Bo-dock (Legacy).lnk',
        ),
        isTrue,
      );
      expect(
        WindowsDesktopShellService.isSelfBodockShortcut(
          r'C:\Users\Public\Desktop\보독 교실.lnk',
          targetPath: r'C:\Users\Teacher\AppData\Local\Bo-dock\Bo-dock.exe',
        ),
        isTrue,
      );
      expect(
        WindowsDesktopShellService.isSelfBodockShortcut(
          r'C:\Users\Public\Desktop\Google Chrome.lnk',
          targetPath: r'C:\Program Files\Google\Chrome\Application\chrome.exe',
        ),
        isFalse,
      );
    });

    test('Runner.rc preserves functional Windows identifiers (Bo-dock / Bodock / Bo-dock.exe)', () {
      final rc = File('windows/runner/Runner.rc');
      expect(rc.existsSync(), isTrue);
      final text = rc.readAsStringSync();
      expect(text, contains('"ProductName", "Bo-dock"'));
      expect(text, contains('"FileDescription", "Bodock"'));
      expect(text, contains('"OriginalFilename", "Bo-dock.exe"'));
    });
  });
}
