import 'package:bodock_kernel/bodock_kernel.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../models/launcher_item.dart';

/// Scans real installed OS applications AND extracts their real icons as Base64 PNG
/// on Windows (Start Menu .lnk + System.Drawing.Icon) and macOS (/Applications .app + sips).
List<Map<String, dynamic>> _parseWindowsAppsJsonInIsolate(String raw) {
  final decoded = jsonDecode(raw);
  final list = decoded is List ? decoded : [decoded];
  final out = <Map<String, dynamic>>[];
  for (final m in list.whereType<Map>()) {
    out.add(<String, dynamic>{
      'name': (m['name'] ?? '').toString(),
      'path': (m['path'] ?? '').toString(),
      'iconBase64': m['iconBase64'] is String ? m['iconBase64'] as String : null,
    });
  }
  return out;
}

class DesktopSystemAppsService {
  static const int cacheSchemaVersion = 1;
  static Future<List<LauncherItem>>? _inFlightWindowsScan;
  static Future<List<LauncherItem>>? _inFlightMacOsScan;
  static int _macOsTempFileCounter = 0;
  static List<LauncherItem>? _memoryCache;
  static String? _memoryCachePlatform;
  static int? _memoryCacheScannedAtMs;

  @visibleForTesting
  static Duration cacheTtl = const Duration(hours: 6);

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @visibleForTesting
  static File? cacheFileOverride;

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
    _memoryCache = null;
    _memoryCachePlatform = null;
    _memoryCacheScannedAtMs = null;
    cacheTtl = const Duration(hours: 6);
    clock = DateTime.now;
    cacheFileOverride = null;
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

  static String? _activePlatformKey() {
    if (kIsWeb) return null;
    if (isWindowsOverride ?? Platform.isWindows) return 'windows';
    if (isMacOsOverride ?? Platform.isMacOS) return 'macos';
    return null;
  }

  static bool _shouldUseDiskCache() {
    if (cacheFileOverride != null) return true;
    // Isolate unit tests that inject mock process runners without a cache file
    // from reading/writing host-machine cache files.
    final hasMockRunner = windowsProcessRunnerOverride != null ||
        windowsProcessStarterOverride != null ||
        macOsProcessStarterOverride != null ||
        macOsAppsDirsOverride != null;
    return !hasMockRunner;
  }

  static File _resolveCacheFile() {
    if (cacheFileOverride != null) return cacheFileOverride!;
    if (Platform.isWindows) {
      final base = Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
      return File('$base\\Bodock\\desktop_apps_cache_v$cacheSchemaVersion.json');
    }
    if (Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
      return File('$home/Library/Caches/Bodock/desktop_apps_cache_v$cacheSchemaVersion.json');
    }
    return File('${Directory.systemTemp.path}/bodock_desktop_apps_cache_v$cacheSchemaVersion.json');
  }

  static Future<({List<LauncherItem> items, int scannedAtMs})?> _readDiskCache(
    String platformKey,
  ) async {
    if (!_shouldUseDiskCache()) return null;
    try {
      final file = _resolveCacheFile();
      if (!await file.exists()) return null;
      if (BodockSafePrefsGuard.hasSymlinkInHierarchySync(file.path)) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['schemaVersion'] != cacheSchemaVersion) return null;
      if (decoded['platform'] != platformKey) return null;
      final scannedAtMs = decoded['scannedAtEpochMs'];
      if (scannedAtMs is! int || scannedAtMs <= 0) return null;
      final rawItems = decoded['items'];
      if (rawItems is! List) return null;
      var id = platformKey == 'windows' ? -5000 : -6000;
      final prefix = platformKey == 'windows' ? 'win:' : 'mac:';
      final items = <LauncherItem>[];
      for (final entry in rawItems.whereType<Map>()) {
        final name = (entry['name'] ?? '').toString();
        final path = (entry['path'] ?? '').toString();
        if (name.isEmpty || path.isEmpty) continue;
        if (isSelfBodockDesktopApp(name, launchPath: path)) continue;
        final iconB64 = entry['iconBase64'] is String
            ? entry['iconBase64'] as String
            : null;
        items.add(
          LauncherItem(
            id: id--,
            title: name,
            itemType: AospFavorites.itemTypeApplication,
            packageName: '$prefix$path',
            iconBase64: iconB64,
            colorValue: 0xFF334155,
          ),
        );
      }
      if (items.isEmpty) return null;
      return (items: items, scannedAtMs: scannedAtMs);
    } catch (e) {
      debugPrint(
        '[DesktopSystemApps] disk cache read failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return null;
    }
  }

  static Future<void> _writeDiskCache(
    String platformKey,
    List<LauncherItem> items,
    int scannedAtMs,
  ) async {
    if (items.isEmpty || !_shouldUseDiskCache()) return;
    try {
      final file = _resolveCacheFile();
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      final prefix = platformKey == 'windows' ? 'win:' : 'mac:';
      final payload = <String, dynamic>{
        'schemaVersion': cacheSchemaVersion,
        'platform': platformKey,
        'scannedAtEpochMs': scannedAtMs,
        'items': items.map((item) {
          final pkg = item.packageName ?? '';
          final rawPath = pkg.startsWith(prefix) ? pkg.substring(prefix.length) : pkg;
          return <String, dynamic>{
            'name': item.title,
            'path': rawPath,
            if (item.iconBase64 != null) 'iconBase64': item.iconBase64,
          };
        }).toList(growable: false),
      };
      await BodockSafePrefsGuard.writeJsonAtomic(file.path, jsonEncode(payload));
    } catch (e) {
      debugPrint(
        '[DesktopSystemApps] disk cache write failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
  }

  static Future<List<LauncherItem>> _runPlatformScanAndCache(
    String platformKey, {
    ValueChanged<List<LauncherItem>>? onRefreshed,
  }) async {
    final future = platformKey == 'windows'
        ? (_inFlightWindowsScan ??= _scanWindowsApps()
            .whenComplete(() => _inFlightWindowsScan = null))
        : (_inFlightMacOsScan ??= _scanMacOsApps()
            .whenComplete(() => _inFlightMacOsScan = null));
    final scanned = await future;
    if (scanned.isNotEmpty) {
      final nowMs = clock().millisecondsSinceEpoch;
      _memoryCache = List<LauncherItem>.unmodifiable(scanned);
      _memoryCachePlatform = platformKey;
      _memoryCacheScannedAtMs = nowMs;
      await _writeDiskCache(platformKey, scanned, nowMs);
      onRefreshed?.call(scanned);
    }
    return scanned;
  }

  /// Scans installed desktop apps using a TTL disk/memory cache with
  /// stale-while-revalidate refresh so opening the All Apps drawer never
  /// blocks for 20-30 seconds on cold PowerShell COM scans (BDK-R45-03).
  static Future<List<LauncherItem>> scanDesktopApps({
    bool forceRefresh = false,
    ValueChanged<List<LauncherItem>>? onRefreshed,
  }) async {
    final platformKey = _activePlatformKey();
    if (platformKey == null) return const [];

    if (!forceRefresh && _shouldUseDiskCache()) {
      final nowMs = clock().millisecondsSinceEpoch;
      List<LauncherItem>? cachedItems;
      int? cachedAtMs;

      if (_memoryCache != null &&
          _memoryCachePlatform == platformKey &&
          _memoryCacheScannedAtMs != null &&
          _memoryCache!.isNotEmpty) {
        cachedItems = _memoryCache;
        cachedAtMs = _memoryCacheScannedAtMs;
      } else {
        final disk = await _readDiskCache(platformKey);
        if (disk != null) {
          cachedItems = List<LauncherItem>.unmodifiable(disk.items);
          cachedAtMs = disk.scannedAtMs;
          _memoryCache = cachedItems;
          _memoryCachePlatform = platformKey;
          _memoryCacheScannedAtMs = cachedAtMs;
        }
      }

      if (cachedItems != null && cachedAtMs != null && cachedItems.isNotEmpty) {
        final ageMs = nowMs - cachedAtMs;
        final isFresh = ageMs >= 0 && ageMs < cacheTtl.inMilliseconds;
        if (isFresh) {
          return cachedItems;
        }
        // Stale-while-revalidate: return cached apps immediately and refresh in background.
        unawaited(
          _runPlatformScanAndCache(platformKey, onRefreshed: onRefreshed)
              .catchError((Object e) {
            debugPrint(
              '[DesktopSystemApps] background cache refresh failed: ${BodockErrorSanitizer.sanitize(e)}',
            );
            return const <LauncherItem>[];
          }),
        );
        return cachedItems;
      }
    }

    return _runPlatformScanAndCache(platformKey, onRefreshed: onRefreshed);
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
    } catch (e) {
      debugPrint('[Class] launchDesktopApp failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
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
        final parsedEntries = raw.length > 4096
            ? await Isolate.run(() => _parseWindowsAppsJsonInIsolate(raw))
            : _parseWindowsAppsJsonInIsolate(raw);
        var id = -5000;
        final items = <LauncherItem>[];
        for (final m in parsedEntries) {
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
      } catch (e) {
        debugPrint('[Class] temp icon file delete failed: ${BodockErrorSanitizer.sanitize(e)}');
      }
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
        } catch (e) {
          debugPrint('[Class] macOS app icon extraction failed: ${BodockErrorSanitizer.sanitize(e)}');
        }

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
