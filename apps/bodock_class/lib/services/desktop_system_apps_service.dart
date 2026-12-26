import 'package:bodock_kernel/bodock_kernel.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/launcher_item.dart';

/// Scans real installed OS applications AND extracts their real icons as Base64 PNG
/// on Windows (Start Menu .lnk + System.Drawing.Icon) and macOS (/Applications .app + sips).
class DesktopSystemAppsService {
  static Future<List<LauncherItem>>? _inFlightWindowsScan;
  static Future<List<LauncherItem>>? _inFlightMacOsScan;
  static int _macOsTempFileCounter = 0;

  @visibleForTesting
  static Duration windowsScanTimeout = const Duration(seconds: 40);

  @visibleForTesting
  static Duration macOsSipsTimeout = const Duration(seconds: 10);

  @visibleForTesting
  static bool? isWindowsOverride;

  @visibleForTesting
  static bool? isMacOsOverride;

  @visibleForTesting
  static List<String>? macOsAppsDirsOverride;

  @visibleForTesting
  static Future<Process> Function(
    String executable,
    List<String> arguments,
  )? macOsProcessStarterOverride;

  @visibleForTesting
  static Future<ProcessResult> Function(
    String executable,
    List<String> arguments,
  )? windowsProcessRunnerOverride;

  @visibleForTesting
  static Future<Process> Function(
    String executable,
    List<String> arguments,
  )? windowsProcessStarterOverride;

  @visibleForTesting
  static const String windowsScanPowerShellScript = r'''
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Drawing
$ws = New-Object -ComObject WScript.Shell
$dirs = @("$env:ProgramData\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Windows\Start Menu\Programs")
$seen = @{}
$out = @()
foreach ($d in $dirs) {
  if (-not (Test-Path $d)) { continue }
  Get-ChildItem -Path $d -Filter *.lnk -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
    $name = [System.IO.Path]::GetFileNameWithoutExtension($_.Name)
    if ($name -match 'uninstall|제거|readme|help') { return }
    if (($name -replace '[\s_-]+', '').ToLowerInvariant() -eq 'bodock') { return }
    $key = $name.ToLowerInvariant()
    if ($seen.ContainsKey($key)) { return }
    $seen[$key] = $true
    $iconB64 = $null
    try {
      $sc = $ws.CreateShortcut($_.FullName)
      $target = $sc.TargetPath
      if ($target -and ($target -notlike '\\*') -and (Test-Path -LiteralPath $target)) {
        $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($target)
        if ($ico) {
          $bmp = $ico.ToBitmap()
          $ms = New-Object System.IO.MemoryStream
          $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
          $iconB64 = [Convert]::ToBase64String($ms.ToArray())
          $ms.Dispose(); $bmp.Dispose(); $ico.Dispose()
        }
      }
    } catch {}
    $out += [PSCustomObject]@{ name = $name; path = $_.FullName; iconBase64 = $iconB64 }
  }
}
$out | Sort-Object name | ConvertTo-Json -Compress
''';

  @visibleForTesting
  static void resetForTest() {
    _inFlightWindowsScan = null;
    _inFlightMacOsScan = null;
    _macOsTempFileCounter = 0;
    windowsScanTimeout = const Duration(seconds: 40);
    macOsSipsTimeout = const Duration(seconds: 10);
    isWindowsOverride = null;
    isMacOsOverride = null;
    macOsAppsDirsOverride = null;
    windowsProcessRunnerOverride = null;
    windowsProcessStarterOverride = null;
    macOsProcessStarterOverride = null;
  }

  /// Runs a subprocess and forcefully kills it on [TimeoutException] so hung
  /// PowerShell scans do not pile up across retries or lazy rescans.
  @visibleForTesting
  static Future<ProcessResult> runProcessWithKill(
    String executable,
    List<String> arguments,
    Duration timeout, {
    Future<Process> Function(String executable, List<String> arguments)?
        processStarter,
  }) async {
    final starter =
        processStarter ?? windowsProcessStarterOverride ?? Process.start;
    final process = await starter(executable, arguments);
    final stdoutFuture = const Utf8Decoder(allowMalformed: true)
        .bind(process.stdout)
        .join();
    final stderrFuture = const Utf8Decoder(allowMalformed: true)
        .bind(process.stderr)
        .join();
    try {
      final exitCode = await process.exitCode.timeout(timeout);
      final outputs = await Future.wait([stdoutFuture, stderrFuture]);
      return ProcessResult(process.pid, exitCode, outputs[0], outputs[1]);
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      unawaited(stdoutFuture.catchError((_) => ''));
      unawaited(stderrFuture.catchError((_) => ''));
      rethrow;
    }
  }

  static Future<List<LauncherItem>> scanDesktopApps() async {
    if (kIsWeb) return const [];
    if (isWindowsOverride ?? Platform.isWindows) {
      return _inFlightWindowsScan ??= _scanWindowsApps()
          .whenComplete(() => _inFlightWindowsScan = null);
    }
    if (isMacOsOverride ?? Platform.isMacOS) {
      return _inFlightMacOsScan ??= _scanMacOsApps()
          .whenComplete(() => _inFlightMacOsScan = null);
    }
    return const [];
  }

  /// S3-04: Returns true when a scanned OS shortcut/bundle represents Bodock
  /// itself (e.g. legacy `Bo-dock.lnk`, `Bodock.lnk`, or `Bo-dock.exe`) so the
  /// All Apps "Windows 앱" / macOS tab does not list Bodock recursively.
  @visibleForTesting
  static bool isSelfBodockDesktopApp(
    String name, {
    String? launchPath,
    String? targetPath,
  }) {
    final compact = name
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\s_-]+'), '');
    if (compact == 'bodock') return true;
    for (final raw in <String?>[launchPath, targetPath]) {
      final norm = (raw ?? '').trim().toLowerCase().replaceAll('/', '\\');
      if (norm.isEmpty) continue;
      if (norm.endsWith('\\bo-dock.exe') ||
          norm.endsWith('\\bodock.exe') ||
          norm.endsWith('\\bo-dock.lnk') ||
          norm.endsWith('\\bodock.lnk') ||
          norm.endsWith('\\bo-dock.app') ||
          norm.endsWith('\\bodock.app')) {
        return true;
      }
    }
    return false;
  }

  @visibleForTesting
  static bool isSafeDesktopLaunchPath(
    String launchPath, {
    required bool isWindows,
    required bool isMacOs,
  }) {
    final trimmed = launchPath.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('-') ||
        trimmed.contains('..') ||
        RegExp(r'[\x00-\x1F\x7F&|;><^%!"`]').hasMatch(trimmed)) {
      return false;
    }
    if (isWindows) {
      return trimmed.toLowerCase().endsWith('.lnk') &&
          RegExp(r'^[A-Za-z]:[\\/]').hasMatch(trimmed);
    }
    if (isMacOs) {
      return trimmed.startsWith('/') && trimmed.toLowerCase().endsWith('.app');
    }
    return false;
  }

  static Future<bool> launchDesktopApp(String launchPath) async {
    if (kIsWeb || launchPath.trim().isEmpty) return false;
    final trimmed = launchPath.trim();
    if (!isSafeDesktopLaunchPath(
      trimmed,
      isWindows: Platform.isWindows,
      isMacOs: Platform.isMacOS,
    )) {
      return false;
    }
    try {
      if (Platform.isWindows) {
        await Process.start(
          'explorer.exe',
          [trimmed],
          runInShell: false,
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', ['-a', trimmed], runInShell: false, mode: ProcessStartMode.detached);
        return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<List<LauncherItem>> _scanWindowsApps() async {
    const maxAttempts = 2;
    final args = [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      windowsScanPowerShellScript,
    ];
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final runner = windowsProcessRunnerOverride;
        final res = await (runner != null
            ? runner('powershell', args).timeout(windowsScanTimeout)
            : runProcessWithKill('powershell', args, windowsScanTimeout));
        if (res.exitCode != 0) {
          debugPrint(
            '[DesktopSystemApps] Windows app scan attempt $attempt/$maxAttempts '
            'failed: exitCode=${res.exitCode} stderr=${BodockErrorSanitizer.sanitize(res.stderr)}',
          );
          continue;
        }
        final raw = (res.stdout?.toString() ?? '').trim();
        if (raw.isEmpty) {
          debugPrint(
            '[DesktopSystemApps] Windows app scan attempt $attempt/$maxAttempts '
            'returned empty stdout.',
          );
          continue;
        }
        final decoded = jsonDecode(raw);
        final list = decoded is List ? decoded : [decoded];
        var id = -5000;
        final items = <LauncherItem>[];
        for (final m in list.whereType<Map>()) {
          final name = (m['name'] ?? '').toString();
          final path = (m['path'] ?? '').toString();
          if (isSelfBodockDesktopApp(name, launchPath: path)) continue;
          final iconB64 = m['iconBase64'] as String?;
          items.add(
            LauncherItem(
              id: id--,
              title: name,
              itemType: AospFavorites.itemTypeApplication,
              packageName: 'win:$path',
              iconBase64: iconB64,
              colorValue: 0xFF334155,
            ),
          );
        }
        return items;
      } catch (e) {
        debugPrint(
          '[DesktopSystemApps] Windows app scan attempt $attempt/$maxAttempts '
          'error: ${BodockErrorSanitizer.sanitize(e)}',
        );
      }
    }
    return const [];
  }

  /// Converts a macOS `.icns` file to a 64x64 Base64 PNG using `sips` with a
  /// hard timeout (`SIGKILL` on hang), PID-scoped temp file path, and guaranteed
  /// `finally` cleanup even when `sips` fails or times out.
  @visibleForTesting
  static Future<String?> extractMacOsIconBase64(
    String icnsPath, {
    Directory? tempDir,
    Future<Process> Function(String executable, List<String> arguments)?
        processStarter,
  }) async {
    final baseTempDir = tempDir ?? Directory.systemTemp;
    final tmpFile = File(
      '${baseTempDir.path}/bodock_ico_${pid}_${++_macOsTempFileCounter}.png',
    );
    try {
      final sips = await runProcessWithKill(
        'sips',
        [
          '-s',
          'format',
          'png',
          '-z',
          '64',
          '64',
          icnsPath,
          '--out',
          tmpFile.path,
        ],
        macOsSipsTimeout,
        processStarter:
            processStarter ?? macOsProcessStarterOverride ?? Process.start,
      );
      if (sips.exitCode == 0 && await tmpFile.exists()) {
        final bytes = await tmpFile.readAsBytes();
        if (bytes.isNotEmpty) {
          return base64Encode(bytes);
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
    }
  }

  static Future<List<LauncherItem>> _scanMacOsApps() async {
    final dirs =
        macOsAppsDirsOverride ?? const ['/Applications', '/System/Applications'];
    final seen = <String>{};
    final items = <LauncherItem>[];
    var id = -6000;

    for (final dirPath in dirs) {
      final dir = Directory(dirPath);
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! Directory || !entity.path.endsWith('.app')) continue;
        final baseName = entity.uri.pathSegments
            .where((s) => s.isNotEmpty)
            .last
            .replaceAll('.app', '');
        if (isSelfBodockDesktopApp(baseName, launchPath: entity.path)) continue;
        if (!seen.add(baseName.toLowerCase())) continue;

        String? iconB64;
        try {
          final resDir = Directory('${entity.path}/Contents/Resources');
          if (await resDir.exists()) {
            File? icns;
            await for (final f in resDir.list(followLinks: false)) {
              if (f is File && f.path.toLowerCase().endsWith('.icns')) {
                icns = f;
                break;
              }
            }
            if (icns != null) {
              iconB64 = await extractMacOsIconBase64(icns.path);
            }
          }
        } catch (_) {}

        items.add(
          LauncherItem(
            id: id--,
            title: baseName,
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'mac:${entity.path}',
            iconBase64: iconB64,
            colorValue: 0xFF334155,
          ),
        );
      }
    }
    items.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return items;
  }
}
