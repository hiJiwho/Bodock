import 'dart:io';

import 'package:flutter/services.dart';

/// Creates native per-module app shortcuts when a module is installed in Bo-dock Tools:
/// - Android: pinned home-screen shortcut via ShortcutManagerCompat (`bodocktools://module/<id>`)
/// - Windows: Desktop & Start Menu `.lnk` shortcut launching `bodock_tools.exe --module=<id>`
class ModuleShortcutService {
  static const MethodChannel _channel =
      MethodChannel('com.bodock.tools/shortcut');

  static Future<String?> getInitialModuleDeepLink() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('getInitialModuleId');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> createModuleShortcut({
    required String moduleId,
    required String label,
  }) async {
    if (Platform.isAndroid) {
      try {
        final ok = await _channel.invokeMethod<bool>('pinModuleShortcut', {
          'moduleId': moduleId,
          'label': label,
        });
        return ok ?? false;
      } catch (_) {
        return false;
      }
    }
    if (Platform.isWindows) {
      return _createWindowsShortcut(moduleId: moduleId, label: label);
    }
    return false;
  }

  static Future<bool> _createWindowsShortcut({
    required String moduleId,
    required String label,
  }) async {
    try {
      final exe = Platform.resolvedExecutable;
      final safeName = label.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final script = '''
\$ws = New-Object -ComObject WScript.Shell
\$desktop = [Environment]::GetFolderPath('Desktop')
\$lnk = \$ws.CreateShortcut("\$desktop\\Bo-dock - $safeName.lnk")
\$lnk.TargetPath = "$exe"
\$lnk.Arguments = "--module=$moduleId"
\$lnk.Description = "Bo-dock Module: $safeName"
\$lnk.Save()
''';
      final res = await Process.run(
        'powershell',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', script],
      );
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}
