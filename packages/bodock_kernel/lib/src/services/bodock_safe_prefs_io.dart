import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

/// Diagnostic record describing a SharedPreferences corruption detection or
/// startup recovery event.
class BodockPrefsRecoveryEvent {
  const BodockPrefsRecoveryEvent({
    required this.filePath,
    required this.reason,
    required this.byteLength,
    required this.timestamp,
    this.backupPath,
    this.detail,
  });

  final String filePath;
  final String? backupPath;
  final String reason;
  final int byteLength;
  final DateTime timestamp;
  final String? detail;

  Map<String, Object?> toJson() => <String, Object?>{
        'filePath': filePath,
        'backupPath': backupPath,
        'reason': reason,
        'byteLength': byteLength,
        'timestamp': timestamp.toUtc().toIso8601String(),
        if (detail != null) 'detail': detail,
      };

  String toLogLine() {
    final backupPart = backupPath != null ? ' backup=$backupPath' : '';
    final detailPart = detail != null ? ' detail=$detail' : '';
    return '[BodockSafePrefs] recovery reason=$reason bytes=$byteLength '
        'path=$filePath$backupPart ts=${timestamp.toUtc().toIso8601String()}'
        '$detailPart';
  }
}

/// Validates, quarantines, recovers, and atomically persists Windows
/// `shared_preferences.json` so power-loss / hard-reset corruption (such as
/// all-`0x00` NUL bytes) never causes `SharedPreferences.getInstance()` to
/// hang startup on the splash screen.
class BodockSafePrefsGuard {
  BodockSafePrefsGuard._();

  static const String defaultCompanyDir = 'com.launcher3';
  static const String defaultProductDir = 'Bo-dock';
  static const String splitProductDir = 'Bodock';
  static const String defaultPrefsFileName = 'shared_preferences.json';
  static const String defaultRecoveryLogFileName =
      'shared_preferences_recovery.log';

  static BodockPrefsRecoveryEvent? _lastRecovery;
  static final List<BodockPrefsRecoveryEvent> _recoveryHistory =
      <BodockPrefsRecoveryEvent>[];

  /// Most recent recovery event recorded in this process, if any.
  static BodockPrefsRecoveryEvent? get lastRecovery => _lastRecovery;

  /// All recovery events recorded in this process.
  static List<BodockPrefsRecoveryEvent> get recoveryHistory =>
      List<BodockPrefsRecoveryEvent>.unmodifiable(_recoveryHistory);

  /// Clears in-memory recovery diagnostics (for unit tests only).
  @visibleForTesting
  static void clearDiagnosticsForTesting() {
    _lastRecovery = null;
    _recoveryHistory.clear();
  }

  /// Resolves `%APPDATA%\com.launcher3\<productDir>\shared_preferences.json` on
  /// Windows. Returns `null` on non-Windows platforms (unless [forceWindows] is
  /// set for testing) or when `APPDATA` is missing/empty.
  static String? resolveDefaultWindowsPrefsPath({
    Map<String, String>? envOverride,
    bool forceWindows = false,
    String productDir = defaultProductDir,
  }) {
    if (!forceWindows && !Platform.isWindows) return null;
    final env = envOverride ?? Platform.environment;
    final appData = env['APPDATA']?.trim();
    if (appData == null || appData.isEmpty) return null;
    final sep = appData.contains('\\') ? '\\' : Platform.pathSeparator;
    final normalized =
        appData.endsWith('\\') || appData.endsWith('/') ? appData.substring(0, appData.length - 1) : appData;
    return '$normalized$sep$defaultCompanyDir$sep$productDir$sep$defaultPrefsFileName';
  }

  /// S3-03: Migrates a valid `shared_preferences.json` created under the
  /// temporary R38/R39 `Bodock` product directory back into the canonical
  /// `Bo-dock` directory when the canonical file is missing or lacks an OOBE
  /// profile, without ever overwriting an existing valid canonical profile.
  static bool migrateSplitProductPrefsSync({
    String? canonicalPrefsPath,
    String? splitPrefsPath,
  }) {
    File? tmpFile;
    try {
      final canonicalPath =
          canonicalPrefsPath ?? resolveDefaultWindowsPrefsPath();
      final splitPath = splitPrefsPath ??
          resolveDefaultWindowsPrefsPath(productDir: splitProductDir);
      if (canonicalPath == null ||
          canonicalPath.isEmpty ||
          splitPath == null ||
          splitPath.isEmpty ||
          canonicalPath == splitPath) {
        return false;
      }
      if (FileSystemEntity.isLinkSync(canonicalPath) ||
          FileSystemEntity.isLinkSync(splitPath)) {
        return false;
      }
      final splitFile = File(splitPath);
      if (!splitFile.existsSync()) return false;
      final splitBytes = splitFile.readAsBytesSync();
      if (inspectCorruptionReason(splitBytes) != null) return false;

      final canonicalFile = File(canonicalPath);
      if (canonicalFile.existsSync()) {
        final canonicalBytes = canonicalFile.readAsBytesSync();
        if (inspectCorruptionReason(canonicalBytes) == null) {
          final decoded = jsonDecode(utf8.decode(canonicalBytes));
          if (decoded is Map && decoded.isNotEmpty) {
            return false;
          }
        } else {
          _tryQuarantineRenameSync(canonicalFile, DateTime.now().toUtc());
        }
      }

      canonicalFile.parent.createSync(recursive: true);
      tmpFile = File('$canonicalPath.$pid.${++_tmpWriteSeq}.migrate.tmp');
      tmpFile.writeAsBytesSync(splitBytes, flush: true);
      tmpFile.renameSync(canonicalPath);
      tmpFile = null;
      return true;
    } catch (e) {
      debugPrint('[BodockSafePrefs] migrateSplitProductPrefsSync error: $e');
      return false;
    } finally {
      if (tmpFile != null) {
        try {
          if (tmpFile.existsSync()) tmpFile.deleteSync();
        } catch (cleanupErr) {
          debugPrint('[BodockSafePrefs] migrate tmp cleanup skipped: $cleanupErr');
        }
      }
    }
  }

  /// Inspects raw bytes of a `shared_preferences.json` file.
  ///
  /// Returns `null` when [bytes] represent a valid UTF-8 JSON object (`Map`),
  /// or a machine-readable reason string (`'empty'`, `'all_nul'`,
  /// `'contains_nul'`, `'invalid_json'`, `'non_object_json'`).
  static String? inspectCorruptionReason(List<int> bytes) {
    if (bytes.isEmpty) {
      return 'empty';
    }
    var nonZeroCount = 0;
    var hasNul = false;
    for (final b in bytes) {
      if (b == 0) {
        hasNul = true;
      } else {
        nonZeroCount++;
      }
    }
    if (nonZeroCount == 0) {
      return 'all_nul';
    }
    if (hasNul) {
      return 'contains_nul';
    }
    final String text;
    try {
      text = utf8.decode(bytes);
    } catch (_) {
      return 'invalid_json';
    }
    if (text.trim().isEmpty) {
      return 'empty';
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        return 'non_object_json';
      }
      return null;
    } catch (_) {
      return 'invalid_json';
    }
  }

  /// Formats a filesystem-safe UTC timestamp (`YYYYMMDDTHHMMSSZ`).
  static String _formatTimestamp(DateTime dt) {
    final utc = dt.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${utc.year.toString().padLeft(4, '0')}'
        '${two(utc.month)}'
        '${two(utc.day)}'
        'T${two(utc.hour)}'
        '${two(utc.minute)}'
        '${two(utc.second)}Z';
  }

  static String _uniqueBackupPath(String filePath, DateTime timestamp) {
    final base = '$filePath.corrupt-${_formatTimestamp(timestamp)}';
    if (!File(base).existsSync()) return base;
    for (var i = 1; i <= 999; i++) {
      final candidate = '$base-$i';
      if (!File(candidate).existsSync()) return candidate;
    }
    return '$base-${timestamp.microsecondsSinceEpoch}';
  }

  static String _defaultRecoveryLogPath(String prefsFilePath) {
    final parent = File(prefsFilePath).parent.path;
    final sep = parent.contains('\\') ? '\\' : Platform.pathSeparator;
    return '$parent$sep$defaultRecoveryLogFileName';
  }

  static void _recordEvent(
    BodockPrefsRecoveryEvent event, {
    bool writeRecoveryLog = true,
    String? recoveryLogPath,
  }) {
    _lastRecovery = event;
    _recoveryHistory.add(event);
    debugPrint(event.toLogLine());
    if (!writeRecoveryLog) return;
    try {
      final logPath = recoveryLogPath ?? _defaultRecoveryLogPath(event.filePath);
      if (FileSystemEntity.isLinkSync(logPath)) return;
      final logFile = File(logPath);
      if (!logFile.parent.existsSync()) {
        logFile.parent.createSync(recursive: true);
      }
      final mode =
          logFile.existsSync() && logFile.lengthSync() > 2 * 1024 * 1024
              ? FileMode.write
              : FileMode.append;
      logFile.writeAsStringSync(
        '${jsonEncode(event.toJson())}\n',
        mode: mode,
        flush: true,
      );
    } catch (e) {
      debugPrint('[BodockSafePrefs] Failed to write recovery log: $e');
    }
  }

  /// Synchronously validates [filePath]. If the file exists and is empty,
  /// all-NUL, contains NUL bytes, or is invalid/non-object JSON, quarantines it
  /// by renaming to `<filePath>.corrupt-<timestamp>` and records a
  /// [BodockPrefsRecoveryEvent].
  ///
  /// Returns `null` when the file does not exist or is valid JSON object.
  static BodockPrefsRecoveryEvent? validateAndQuarantineFileSync(
    String filePath, {
    DateTime Function()? now,
    bool writeRecoveryLog = true,
    String? recoveryLogPath,
  }) {
    final file = File(filePath);
    if (!file.existsSync()) return null;

    final ts = (now ?? DateTime.now)().toUtc();
    List<int> bytes;
    try {
      bytes = file.readAsBytesSync();
    } catch (e) {
      final backupPath = _tryQuarantineRenameSync(file, ts);
      final event = BodockPrefsRecoveryEvent(
        filePath: filePath,
        backupPath: backupPath,
        reason: 'read_error',
        byteLength: 0,
        timestamp: ts,
        detail: e.toString(),
      );
      _recordEvent(
        event,
        writeRecoveryLog: writeRecoveryLog,
        recoveryLogPath: recoveryLogPath,
      );
      return event;
    }

    final reason = inspectCorruptionReason(bytes);
    if (reason == null) return null;

    final backupPath = _tryQuarantineRenameSync(file, ts);
    final event = BodockPrefsRecoveryEvent(
      filePath: filePath,
      backupPath: backupPath,
      reason: reason,
      byteLength: bytes.length,
      timestamp: ts,
      detail: backupPath == null ? 'quarantine rename failed' : null,
    );
    _recordEvent(
      event,
      writeRecoveryLog: writeRecoveryLog,
      recoveryLogPath: recoveryLogPath,
    );
    return event;
  }

  static String? _tryQuarantineRenameSync(File file, DateTime ts) {
    final targetPath = _uniqueBackupPath(file.path, ts);
    try {
      file.renameSync(targetPath);
      return targetPath;
    } catch (renameErr) {
      debugPrint(
        '[BodockSafePrefs] rename failed ($renameErr), attempting copy+delete',
      );
      var copied = false;
      try {
        if (FileSystemEntity.isLinkSync(targetPath)) {
          return null;
        }
        file.copySync(targetPath);
        copied = true;
        file.deleteSync();
        return targetPath;
      } catch (copyErr) {
        if (copied) {
          try {
            final orphan = File(targetPath);
            if (orphan.existsSync()) orphan.deleteSync();
          } catch (cleanupErr) {
            debugPrint('[BodockSafePrefs] quarantine orphan cleanup skipped: $cleanupErr');
          }
        }
        debugPrint('[BodockSafePrefs] quarantine copy+delete failed: $copyErr');
        return null;
      }
    }
  }

  /// Async wrapper around [validateAndQuarantineFileSync].
  static Future<BodockPrefsRecoveryEvent?> validateAndQuarantineFile(
    String filePath, {
    DateTime Function()? now,
    bool writeRecoveryLog = true,
    String? recoveryLogPath,
  }) async {
    return validateAndQuarantineFileSync(
      filePath,
      now: now,
      writeRecoveryLog: writeRecoveryLog,
      recoveryLogPath: recoveryLogPath,
    );
  }

  /// Validates and quarantines the startup `shared_preferences.json` file.
  /// Never throws; safe to call unconditionally before `runApp(...)`.
  static BodockPrefsRecoveryEvent? ensureHealthyStartupPrefsSync({
    String? prefsPathOverride,
    String? recoveryLogPath,
    DateTime Function()? now,
  }) {
    try {
      final path = prefsPathOverride ?? resolveDefaultWindowsPrefsPath();
      if (path == null || path.isEmpty) return null;
      if (prefsPathOverride == null) {
        migrateSplitProductPrefsSync(canonicalPrefsPath: path);
      }
      return validateAndQuarantineFileSync(
        path,
        now: now,
        recoveryLogPath: recoveryLogPath,
      );
    } catch (e) {
      debugPrint('[BodockSafePrefs] ensureHealthyStartupPrefsSync error: $e');
      return null;
    }
  }

  /// Async wrapper around [ensureHealthyStartupPrefsSync].
  static Future<BodockPrefsRecoveryEvent?> ensureHealthyStartupPrefs({
    String? prefsPathOverride,
    String? recoveryLogPath,
    DateTime Function()? now,
  }) async {
    return ensureHealthyStartupPrefsSync(
      prefsPathOverride: prefsPathOverride,
      recoveryLogPath: recoveryLogPath,
      now: now,
    );
  }

  /// Records a runtime initialization/parse exception even when the backing
  /// file path could not be directly quarantined.
  static void recordInitFailure({
    required String filePath,
    required Object error,
    String reason = 'init_exception',
    String? backupPath,
    DateTime Function()? now,
  }) {
    final event = BodockPrefsRecoveryEvent(
      filePath: filePath,
      backupPath: backupPath,
      reason: reason,
      byteLength: 0,
      timestamp: (now ?? DateTime.now)().toUtc(),
      detail: error.toString(),
    );
    _recordEvent(event, writeRecoveryLog: false);
  }

  /// Safely obtains [SharedPreferences] without allowing corrupt backing JSON
  /// to abort or hang startup. On failure: records the failure, attempts to
  /// quarantine the corrupt file once, retries [getter] once, and returns
  /// `null` if recovery still fails so callers can boot with defaults.
  static Future<SharedPreferences?> safeGetInstance({
    Future<SharedPreferences> Function()? getter,
    String? prefsPathOverride,
    String? recoveryLogPath,
    DateTime Function()? now,
  }) async {
    final resolve = getter ?? SharedPreferences.getInstance;
    try {
      return await resolve();
    } catch (e) {
      final path = prefsPathOverride ?? resolveDefaultWindowsPrefsPath();
      BodockPrefsRecoveryEvent? quarantineEvent;
      if (path != null && path.isNotEmpty) {
        quarantineEvent = await validateAndQuarantineFile(
          path,
          now: now,
          recoveryLogPath: recoveryLogPath,
        );
      }
      if (quarantineEvent == null) {
        recordInitFailure(
          filePath: path ?? defaultPrefsFileName,
          error: e,
          now: now,
        );
      }
      try {
        return await resolve();
      } catch (retryError) {
        recordInitFailure(
          filePath: path ?? defaultPrefsFileName,
          error: retryError,
          reason: 'init_retry_failed',
          backupPath: quarantineEvent?.backupPath,
          now: now,
        );
        return null;
      }
    }
  }

  static int _tmpWriteSeq = 0;
  static final Map<String, Future<void>> _writeChains =
      <String, Future<void>>{};

  /// Atomically writes [jsonContent] to [filePath] via a unique `.tmp` file +
  /// `flush: true` + `renameSync` (with Windows `copySync` fallback). Refuses
  /// to overwrite the target with empty or invalid/non-object JSON.
  static void writeJsonAtomicSync(
    String filePath,
    String jsonContent,
  ) {
    final encoded = utf8.encode(jsonContent);
    final reason = inspectCorruptionReason(encoded);
    if (reason != null) {
      throw FormatException(
        'Refusing atomic prefs write: invalid JSON object ($reason)',
      );
    }
    final target = File(filePath);
    if (!target.parent.existsSync()) {
      target.parent.createSync(recursive: true);
    }
    final tmpFile = File('$filePath.$pid.${++_tmpWriteSeq}.tmp');
    try {
      tmpFile.writeAsBytesSync(encoded, flush: true);
      var renamed = false;
      FileSystemException? lastRenameErr;
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          tmpFile.renameSync(filePath);
          renamed = true;
          break;
        } on FileSystemException catch (e) {
          lastRenameErr = e;
          if (FileSystemEntity.isLinkSync(filePath)) {
            throw const FileSystemException('Refusing to overwrite symlink target');
          }
          if (attempt < 2) sleep(Duration(milliseconds: 15 * (attempt + 1)));
        }
      }
      if (!renamed) {
        debugPrint(
          '[BodockSafePrefs] renameSync retries exhausted ($lastRenameErr), falling back to copySync',
        );
        tmpFile.copySync(filePath);
      }
    } finally {
      try {
        if (tmpFile.existsSync()) tmpFile.deleteSync();
      } catch (e) {
        debugPrint('[BodockSafePrefs] Failed to remove temp prefs file ${tmpFile.path}: $e');
      }
    }
  }

  /// Async atomic JSON write (serialized per target path with unique `.tmp` +
  /// `flush: true` + `rename` / Windows `copy` fallback). Refuses to overwrite
  /// the target with empty or invalid/non-object JSON.
  static Future<void> writeJsonAtomic(
    String filePath,
    String jsonContent,
  ) {
    final encoded = utf8.encode(jsonContent);
    final reason = inspectCorruptionReason(encoded);
    if (reason != null) {
      return Future<void>.error(
        FormatException(
          'Refusing atomic prefs write: invalid JSON object ($reason)',
        ),
      );
    }
    final prev = _writeChains[filePath] ?? Future<void>.value();
    final completer = Completer<void>();
    late final Future<void> chain;
    chain = prev.catchError((_) {}).then((_) async {
      final target = File(filePath);
      final tmpFile = File('$filePath.$pid.${++_tmpWriteSeq}.tmp');
      try {
        if (!await target.parent.exists()) {
          await target.parent.create(recursive: true);
        }
        await tmpFile.writeAsBytes(encoded, flush: true);
        var renamed = false;
        FileSystemException? lastRenameErr;
        for (var attempt = 0; attempt < 3; attempt++) {
          try {
            await tmpFile.rename(filePath);
            renamed = true;
            break;
          } on FileSystemException catch (e) {
            lastRenameErr = e;
            if (FileSystemEntity.isLinkSync(filePath)) {
              throw const FileSystemException('Refusing to overwrite symlink target');
            }
            if (attempt < 2) {
              await Future<void>.delayed(Duration(milliseconds: 15 * (attempt + 1)));
            }
          }
        }
        if (!renamed) {
          debugPrint(
            '[BodockSafePrefs] rename retries exhausted ($lastRenameErr), falling back to copy',
          );
          await tmpFile.copy(filePath);
        }
        completer.complete();
      } catch (e, st) {
        completer.completeError(e, st);
      } finally {
        try {
          if (await tmpFile.exists()) await tmpFile.delete();
        } catch (e) {
          debugPrint('[BodockSafePrefs] Failed to remove temp prefs file ${tmpFile.path}: $e');
        }
        if (identical(_writeChains[filePath], chain)) {
          _writeChains.remove(filePath);
        }
      }
    });
    _writeChains[filePath] = chain;
    return completer.future;
  }
}
