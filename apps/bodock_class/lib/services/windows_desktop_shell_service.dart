import 'dart:io';

class WindowsSystemAppEntry {
  const WindowsSystemAppEntry({
    required this.name,
    required this.launchPath,
  });

  final String name;
  final String launchPath;
}

typedef WindowsRegCommandRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

class WindowsAutoStartMigrationResult {
  const WindowsAutoStartMigrationResult({
    this.cleanedLegacyNames = const <String>[],
    this.wroteCanonical = false,
    this.removedCanonical = false,
  });

  final List<String> cleanedLegacyNames;
  final bool wroteCanonical;
  final bool removedCanonical;

  bool get changed =>
      cleanedLegacyNames.isNotEmpty || wroteCanonical || removedCanonical;
}

/// Manages Windows boot-time desktop takeover (HKCU Run auto-start + fullscreen shell mode)
/// and scans installed Windows Start Menu apps so real system apps appear in Bo-dock Class.
class WindowsDesktopShellService {
  static const String runRegKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const String runValueName = 'BoDockClass';

  /// Legacy Run value name(s) previously written by the Windows installer
  /// (`tools/installer/BoDockInstaller.cs`) that caused duplicate boot launches.
  static const List<String> legacyRunValueNames = <String>['BoDock'];

  static String canonicalRunCommand(String executablePath) =>
      '"$executablePath" --desktop-takeover';

  static Future<bool> _hasRunValue(
    String valueName,
    WindowsRegCommandRunner runner,
  ) async {
    final res = await runner('reg', ['query', runRegKey, '/v', valueName]);
    return res.exitCode == 0;
  }

  static Future<bool> _deleteRunValue(
    String valueName,
    WindowsRegCommandRunner runner,
  ) async {
    final res = await runner('reg', [
      'delete',
      runRegKey,
      '/v',
      valueName,
      '/f',
    ]);
    return res.exitCode == 0;
  }

  /// Sets the single canonical Windows boot auto-start entry ([runValueName])
  /// and removes any duplicate legacy Run entries ([legacyRunValueNames]).
  static Future<bool> setBootAutoStart(
    bool enabled, {
    WindowsRegCommandRunner? commandRunner,
    bool? isWindowsOverride,
    String? executablePath,
  }) async {
    final isWin = isWindowsOverride ?? Platform.isWindows;
    if (!isWin) return false;
    final runner = commandRunner ?? Process.run;
    try {
      var ok = false;
      if (enabled) {
        final exe = executablePath ?? Platform.resolvedExecutable;
        final res = await runner('reg', [
          'add',
          runRegKey,
          '/v',
          runValueName,
          '/t',
          'REG_SZ',
          '/d',
          canonicalRunCommand(exe),
          '/f',
        ]);
        ok = res.exitCode == 0;
      } else {
        if (await _hasRunValue(runValueName, runner)) {
          ok = await _deleteRunValue(runValueName, runner);
        } else {
          ok = true;
        }
      }

      // Always clean up legacy duplicate Run entries so only one entry can ever exist.
      for (final legacyName in legacyRunValueNames) {
        if (await _hasRunValue(legacyName, runner)) {
          await _deleteRunValue(legacyName, runner);
        }
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// Cleans up duplicate/legacy Run entries left by older installers or builds.
  ///
  /// - When [desiredEnabled] is `true`, ensures [runValueName] is registered
  ///   and removes every entry in [legacyRunValueNames].
  /// - When [desiredEnabled] is `false`, ensures both [runValueName] and every
  ///   entry in [legacyRunValueNames] are removed.
  /// - When [desiredEnabled] is `null`, removes legacy entries; if a legacy
  ///   entry existed and [runValueName] was absent, migrates it to
  ///   [runValueName] so auto-start intent is preserved.
  static Future<WindowsAutoStartMigrationResult> migrateLegacyAutoStart({
    bool? desiredEnabled,
    WindowsRegCommandRunner? commandRunner,
    bool? isWindowsOverride,
    String? executablePath,
  }) async {
    final isWin = isWindowsOverride ?? Platform.isWindows;
    if (!isWin) return const WindowsAutoStartMigrationResult();
    final runner = commandRunner ?? Process.run;
    try {
      final hasCanonical = await _hasRunValue(runValueName, runner);
      final presentLegacy = <String>[];
      for (final legacyName in legacyRunValueNames) {
        if (await _hasRunValue(legacyName, runner)) {
          presentLegacy.add(legacyName);
        }
      }

      var wroteCanonical = false;
      var removedCanonical = false;
      final cleanedLegacy = <String>[];

      if (desiredEnabled == true) {
        if (!hasCanonical) {
          final exe = executablePath ?? Platform.resolvedExecutable;
          final res = await runner('reg', [
            'add',
            runRegKey,
            '/v',
            runValueName,
            '/t',
            'REG_SZ',
            '/d',
            canonicalRunCommand(exe),
            '/f',
          ]);
          wroteCanonical = res.exitCode == 0;
        }
      } else if (desiredEnabled == false) {
        if (hasCanonical) {
          removedCanonical = await _deleteRunValue(runValueName, runner);
        }
      } else if (presentLegacy.isNotEmpty && !hasCanonical) {
        final exe = executablePath ?? Platform.resolvedExecutable;
        final res = await runner('reg', [
          'add',
          runRegKey,
          '/v',
          runValueName,
          '/t',
          'REG_SZ',
          '/d',
          canonicalRunCommand(exe),
          '/f',
        ]);
        wroteCanonical = res.exitCode == 0;
      }

      for (final legacyName in presentLegacy) {
        if (await _deleteRunValue(legacyName, runner)) {
          cleanedLegacy.add(legacyName);
        }
      }

      return WindowsAutoStartMigrationResult(
        cleanedLegacyNames: cleanedLegacy,
        wroteCanonical: wroteCanonical,
        removedCanonical: removedCanonical,
      );
    } catch (_) {
      return const WindowsAutoStartMigrationResult();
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
