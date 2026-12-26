import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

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

  /// Maximum duration to wait for each `reg.exe` registry subprocess call.
  @visibleForTesting
  static Duration regCommandTimeout = const Duration(seconds: 10);

  static Future<ProcessResult> _runReg(
    WindowsRegCommandRunner runner,
    List<String> args,
  ) =>
      runner('reg', args).timeout(regCommandTimeout);

  static String canonicalRunCommand(String executablePath) {
    final clean = executablePath
        .trim()
        .replaceAll(RegExp(r'[\x00-\x1F\x7F"]'), '');
    return '"$clean" --desktop-takeover';
  }

  static Future<bool> _hasRunValue(
    String valueName,
    WindowsRegCommandRunner runner,
  ) async {
    final res = await _runReg(runner, ['query', runRegKey, '/v', valueName]);
    return res.exitCode == 0;
  }

  static Future<String?> _readRunValue(
    String valueName,
    WindowsRegCommandRunner runner,
  ) async {
    final res = await _runReg(runner, ['query', runRegKey, '/v', valueName]);
    if (res.exitCode != 0) return null;
    final out = res.stdout?.toString() ?? '';
    final pattern = RegExp(
      r'^\s*' + RegExp.escape(valueName) + r'\s+REG_(?:EXPAND_)?SZ\s+(.*)$',
      caseSensitive: false,
      multiLine: true,
    );
    final match = pattern.firstMatch(out);
    if (match != null) {
      return (match.group(1) ?? '').trim();
    }
    return '';
  }

  /// Extracts the executable path from a Windows Run command value such as
  /// `"C:\Users\...\launcher3_app.exe" --desktop-takeover`.
  static String extractExePathFromRunCommand(String command) {
    final trimmed = command.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('"')) {
      final endQuote = trimmed.indexOf('"', 1);
      if (endQuote > 1) {
        return trimmed.substring(1, endQuote).trim();
      }
      return trimmed.substring(1).trim();
    }
    final spaceIdx = trimmed.indexOf(RegExp(r'\s'));
    return spaceIdx > 0 ? trimmed.substring(0, spaceIdx).trim() : trimmed;
  }

  /// Normalizes a Windows path for case-insensitive equality comparison.
  static String normalizeWindowsPathForCompare(String path) {
    var normalized = path.trim().replaceAll('/', r'\');
    while (normalized.contains(r'\\') && !normalized.startsWith(r'\\')) {
      normalized = normalized.replaceAll(r'\\', r'\');
    }
    while (normalized.length > 3 && normalized.endsWith(r'\')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized.toLowerCase();
  }

  /// Returns `true` when [rawValue] already points to [currentExe] with the
  /// canonical `--desktop-takeover` flag.
  static bool isCanonicalRunCommandForExe(
    String? rawValue,
    String currentExe,
  ) {
    if (rawValue == null || rawValue.trim().isEmpty) return false;
    final existingExe = extractExePathFromRunCommand(rawValue);
    if (existingExe.isEmpty) return false;
    if (normalizeWindowsPathForCompare(existingExe) !=
        normalizeWindowsPathForCompare(currentExe)) {
      return false;
    }
    return rawValue.toLowerCase().contains('--desktop-takeover');
  }

  static Future<bool> _deleteRunValue(
    String valueName,
    WindowsRegCommandRunner runner,
  ) async {
    final res = await _runReg(runner, [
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
        final res = await _runReg(runner, [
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
    bool Function(String path)? fileExistsOverride,
  }) async {
    final isWin = isWindowsOverride ?? Platform.isWindows;
    if (!isWin) return const WindowsAutoStartMigrationResult();
    final runner = commandRunner ?? Process.run;
    final fileExists = fileExistsOverride;
    try {
      final canonicalValue = await _readRunValue(runValueName, runner);
      final hasCanonical = canonicalValue != null;
      final presentLegacy = <String>[];
      for (final legacyName in legacyRunValueNames) {
        if (await _hasRunValue(legacyName, runner)) {
          presentLegacy.add(legacyName);
        }
      }

      var wroteCanonical = false;
      var removedCanonical = false;
      final cleanedLegacy = <String>[];

      Future<bool> writeCanonicalForCurrentExe() async {
        final exe = executablePath ?? Platform.resolvedExecutable;
        final res = await _runReg(runner, [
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
        return res.exitCode == 0;
      }

      bool isCanonicalStale() {
        if (!hasCanonical) return true;
        final exe = executablePath ?? Platform.resolvedExecutable;
        if (!isCanonicalRunCommandForExe(canonicalValue, exe)) {
          return true;
        }
        final recordedExe = extractExePathFromRunCommand(canonicalValue);
        if (recordedExe.isEmpty) {
          return true;
        }
        if (fileExists != null && !fileExists(recordedExe)) {
          return true;
        }
        return false;
      }

      if (desiredEnabled == true) {
        if (isCanonicalStale()) {
          wroteCanonical = await writeCanonicalForCurrentExe();
        }
      } else if (desiredEnabled == false) {
        if (hasCanonical) {
          removedCanonical = await _deleteRunValue(runValueName, runner);
        }
      } else if (hasCanonical) {
        if (isCanonicalStale()) {
          wroteCanonical = await writeCanonicalForCurrentExe();
        }
      } else if (presentLegacy.isNotEmpty) {
        wroteCanonical = await writeCanonicalForCurrentExe();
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
          final lowerName = name.toLowerCase();
          if (lowerName.contains('uninstall') || lowerName.contains('제거')) {
            continue;
          }
          if (isSelfBodockShortcut(entity.path)) {
            continue;
          }
          if (seen.add(name.toLowerCase())) {
            apps.add(WindowsSystemAppEntry(name: name, launchPath: entity.path));
          }
        }
      }
    }
    apps.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return apps;
  }

  /// BDK-R42-07: Unified self-shortcut filter (handles `Bo-dock`, `Bodock`,
  /// `Bo-dock (Legacy)`, `Bo-dock Class`, and optional `.lnk` target path).
  static String _stripQuotesAndArgs(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('"')) {
      final endQuote = trimmed.indexOf('"', 1);
      if (endQuote > 1) {
        return trimmed.substring(1, endQuote).trim();
      }
      return trimmed.replaceAll('"', '').trim();
    }
    final exeMatch = RegExp(
      r'^(.+\.(?:exe|lnk|url))(?=\s|$)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (exeMatch != null) {
      return exeMatch.group(1)!.trim();
    }
    return trimmed;
  }

  static bool isSelfBodockShortcut(
    String shortcutPath, {
    String? targetPath,
  }) {
    final normPath =
        _stripQuotesAndArgs(shortcutPath).toLowerCase().replaceAll('/', '\\');
    if (normPath.endsWith('\\bo-dock.lnk') ||
        normPath.endsWith('\\bodock.lnk') ||
        normPath.endsWith('\\bo-dock.url') ||
        normPath.endsWith('\\bodock.url') ||
        normPath.endsWith('\\bo-dock (legacy).lnk') ||
        normPath.endsWith('\\bodock (legacy).lnk') ||
        normPath.endsWith('\\bo-dock.exe') ||
        normPath.endsWith('\\bodock.exe')) {
      return true;
    }
    final lastSegment = normPath.split('\\').last;
    var baseName = lastSegment;
    if (baseName.endsWith('.lnk') ||
        baseName.endsWith('.exe') ||
        baseName.endsWith('.url')) {
      baseName = baseName.substring(0, baseName.length - 4);
    }
    final compact = baseName.replaceAll(RegExp(r'[\s_()\-]+'), '');
    if (compact == 'bodock' ||
        compact == 'bodocklegacy' ||
        compact == 'bodockclass' ||
        compact == '보독' ||
        compact == '보독교실' ||
        compact == '보독클래스' ||
        compact == '보독legacy') {
      return true;
    }
    if (targetPath != null && targetPath.trim().isNotEmpty) {
      final normTarget =
          _stripQuotesAndArgs(targetPath).toLowerCase().replaceAll('/', '\\');
      final targetLeaf = normTarget.split('\\').last;
      if (targetLeaf == 'bo-dock.exe' ||
          targetLeaf == 'bodock.exe' ||
          targetLeaf == 'bodock_class.exe' ||
          targetLeaf == 'launcher3_app.exe') {
        return true;
      }
    }
    return false;
  }

  static Future<void> launchWindowsApp(String path) async {
    if (!Platform.isWindows) return;
    final trimmed = path.trim();
    if (trimmed.isEmpty ||
        !trimmed.toLowerCase().endsWith('.lnk') ||
        !RegExp(r'^[A-Za-z]:[\\/]').hasMatch(trimmed) ||
        RegExp(r'[\x00-\x1F\x7F&|;><^%!"`]').hasMatch(trimmed)) {
      return;
    }
    await Process.start(
      'explorer.exe',
      [trimmed],
      runInShell: false,
      mode: ProcessStartMode.detached,
    );
  }
}
