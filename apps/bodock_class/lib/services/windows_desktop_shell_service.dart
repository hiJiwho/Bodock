import 'dart:io';

class WindowsSystemAppEntry {
  const WindowsSystemAppEntry({
    required this.name,
    required this.launchPath,
  });

  final String name;
  final String launchPath;
}

/// Manages Windows boot-time desktop takeover (HKCU Run auto-start + fullscreen shell mode)
/// and scans installed Windows Start Menu apps so real system apps appear in Bo-dock Class.
class WindowsDesktopShellService {
  static const String _runRegKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const String _runValueName = 'BoDockClass';

  static Future<bool> setBootAutoStart(bool enabled) async {
    if (!Platform.isWindows) return false;
    try {
      if (enabled) {
        final exe = Platform.resolvedExecutable;
        final res = await Process.run('reg', [
          'add',
          _runRegKey,
          '/v',
          _runValueName,
          '/t',
          'REG_SZ',
          '/d',
          '"$exe" --desktop-takeover',
          '/f',
        ]);
        return res.exitCode == 0;
      } else {
        final res = await Process.run('reg', [
          'delete',
          _runRegKey,
          '/v',
          _runValueName,
          '/f',
        ]);
        return res.exitCode == 0;
      }
    } catch (_) {
      return false;
    }
  }

  static Future<List<WindowsSystemAppEntry>> scanInstalledApps() async {
    if (!Platform.isWindows) return const [];
    final dirs = <String>[
      if (Platform.environment['ProgramData'] != null)
        '${Platform.environment['ProgramData']}\\Microsoft\\Windows\\Start Menu\\Programs',
      if (Platform.environment['APPDATA'] != null)
        '${Platform.environment['APPDATA']}\\Microsoft\\Windows\\Start Menu\\Programs',
    ];
    final seen = <String>{};
    final apps = <WindowsSystemAppEntry>[];
    for (final path in dirs) {
      final dir = Directory(path);
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File && entity.path.toLowerCase().endsWith('.lnk')) {
          final fileName = entity.uri.pathSegments.last;
          final name = fileName.substring(0, fileName.length - 4);
          if (name.toLowerCase().contains('uninstall')) continue;
          if (seen.add(name.toLowerCase())) {
            apps.add(WindowsSystemAppEntry(name: name, launchPath: entity.path));
          }
        }
      }
    }
    apps.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return apps;
  }

  static Future<void> launchWindowsApp(String path) async {
    if (!Platform.isWindows) return;
    await Process.start(
      'cmd',
      ['/c', 'start', '', path],
      runInShell: false,
      mode: ProcessStartMode.detached,
    );
  }
}
