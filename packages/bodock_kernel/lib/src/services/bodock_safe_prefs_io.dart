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

  static const String splitMergedMtimeKey =
      'flutter.bodock_split_prefs_merged_mtime_ms';
  static const String splitMergedLengthKey =
      'flutter.bodock_split_prefs_merged_len';

  static Map<String, Object?>? _decodeOobeProfileMap(Map<String, Object?> prefs) {
    final raw = prefs['flutter.bodock_oobe_profile_v1'];
    if (raw is Map) {
      return Map<String, Object?>.from(raw);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return Map<String, Object?>.from(decoded);
        }
      } catch (e) {
        debugPrint('[BodockSafePrefs] OOBE profile decode skipped: $e');
      }
    }
    return null;
  }

  static bool _isTruthyOobeFlag(Object? raw) {
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    if (raw is String) {
      final lower = raw.trim().toLowerCase();
      return lower == 'true' || lower == '1' || lower == 'yes';
    }
    return false;
  }

  static bool _isOobeCompletedPrefs(Map<String, Object?> prefs) {
    final profile = _decodeOobeProfileMap(prefs);
    if (profile != null && _isTruthyOobeFlag(profile['oobeCompleted'])) {
      return true;
    }
    return _isTruthyOobeFlag(prefs['flutter.oobeCompleted']);
  }

  static int? _extractProfileUpdatedAtMs(Map<String, Object?> prefs) {
    final profile = _decodeOobeProfileMap(prefs);
    if (profile == null) return null;
    final rawMs = profile['updatedAtMs'];
    if (rawMs is int && rawMs > 0) return rawMs;
    if (rawMs is num && rawMs > 0) return rawMs.toInt();
    final rawIso = profile['updatedAt'];
    if (rawIso is String && rawIso.trim().isNotEmpty) {
      final trimmed = rawIso.trim();
      final hasTz = trimmed.endsWith('Z') ||
          trimmed.endsWith('z') ||
          RegExp(r'[+-]\d{2}(?::?\d{2})?$').hasMatch(trimmed);
      final parsed = DateTime.tryParse(hasTz ? trimmed : '${trimmed}Z');
      if (parsed != null) return parsed.toUtc().millisecondsSinceEpoch;
    }
    return null;
  }

  static bool _isSplitGenerationNewer(
    Map<String, Object?> canonicalMap,
    Map<String, Object?> splitMap,
    DateTime canonicalMtime,
    DateTime splitMtime,
  ) {
    final canonicalCompleted = _isOobeCompletedPrefs(canonicalMap);
    final splitCompleted = _isOobeCompletedPrefs(splitMap);
    if (splitCompleted != canonicalCompleted) {
      return splitCompleted;
    }
    final canonicalUpdatedAt = _extractProfileUpdatedAtMs(canonicalMap);
    final splitUpdatedAt = _extractProfileUpdatedAtMs(splitMap);
    if (canonicalUpdatedAt != null &&
        splitUpdatedAt != null &&
        canonicalUpdatedAt != splitUpdatedAt) {
      return splitUpdatedAt > canonicalUpdatedAt;
    }
    return splitMtime.isAfter(canonicalMtime);
  }

  static String _stripTrailingSeparators(String path) {
    var out = path;
    while (out.length > 1 && (out.endsWith('/') || out.endsWith('\\'))) {
      // Preserve Windows drive roots such as `C:\` or `C:/`.
      if (out.length == 3 && out[1] == ':') break;
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  /// Returns `true` if [filePath] or any ancestor directory is a symlink.
  /// Strips trailing path separators, fails closed if depth limit is exceeded,
  /// and allows macOS OS-managed `/var`, `/tmp`, and `/etc` root symlinks.
  static bool hasSymlinkInHierarchySync(String filePath) =>
      _hasSymlinkInHierarchySync(filePath);

  static bool _hasSymlinkInHierarchySync(String filePath) {
    try {
      var current = _stripTrailingSeparators(File(filePath).absolute.path);
      for (var depth = 0; depth < 64; depth++) {
        final isMacOsSystemRootLink = Platform.isMacOS &&
            (current == '/var' || current == '/tmp' || current == '/etc');
        if (!isMacOsSystemRootLink && FileSystemEntity.isLinkSync(current)) {
          return true;
        }
        final parent = _stripTrailingSeparators(Directory(current).parent.path);
        if (parent == current || parent.isEmpty) return false;
        current = parent;
      }
      debugPrint('[BodockSafePrefs] symlink hierarchy depth limit exceeded ($filePath)');
      return true;
    } catch (e) {
      debugPrint('[BodockSafePrefs] symlink hierarchy check failed ($filePath): $e');
      return true;
    }
  }

  static void _pruneOldQuarantineFilesSync(
    File originalFile, {
    int keepLatest = 5,
  }) {
    try {
      final parent = originalFile.parent;
      if (!parent.existsSync() || FileSystemEntity.isLinkSync(parent.path)) {
        return;
      }
      final segs = originalFile.uri.pathSegments;
      final baseName = segs.isNotEmpty ? segs.last : defaultPrefsFileName;
      final prefix = '$baseName.corrupt-';
      final backups = parent
          .listSync(followLinks: false)
          .whereType<File>()
          .where((f) {
            final fSegs = f.uri.pathSegments;
            return fSegs.isNotEmpty && fSegs.last.startsWith(prefix);
          })
          .toList()
        ..sort((a, b) => b.path.compareTo(a.path));
      for (final stale in backups.skip(keepLatest)) {
        try {
          stale.deleteSync();
        } catch (e) {
          debugPrint('[BodockSafePrefs] prune old quarantine failed (${stale.path}): $e');
        }
      }
    } catch (e) {
      debugPrint('[BodockSafePrefs] prune quarantine list failed: $e');
    }
  }

  static String _normalizeWriteChainKey(String filePath) {
    final abs = File(filePath).absolute.path;
    return Platform.isWindows ? abs.toLowerCase() : abs;
  }

  static Map<String, Object?> _deepMergeMaps(
    Map<String, Object?> older,
    Map<String, Object?> newer,
  ) {
    final result = Map<String, Object?>.from(older);
    for (final entry in newer.entries) {
      final prev = result[entry.key];
      final next = entry.value;
      if (prev is Map && next is Map) {
        result[entry.key] = _deepMergeMaps(
          prev.map((k, v) => MapEntry(k.toString(), v)),
          next.map((k, v) => MapEntry(k.toString(), v)),
        );
      } else {
        result[entry.key] = next;
      }
    }
    return result;
  }

  static void _mergeOobeProfileKey(
    Map<String, Object?> merged,
    Map<String, Object?> older,
    Map<String, Object?> newer,
  ) {
    const profileKey = 'flutter.bodock_oobe_profile_v1';
    final olderProfile = _decodeOobeProfileMap(older);
    final newerProfile = _decodeOobeProfileMap(newer);
    if (olderProfile != null && newerProfile == null) {
      merged[profileKey] = older[profileKey];
      return;
    }
    if (olderProfile == null || newerProfile == null) return;
    final combined = _deepMergeMaps(olderProfile, newerProfile);
    if (newer[profileKey] is String) {
      merged[profileKey] = jsonEncode(combined);
    } else {
      merged[profileKey] = combined;
    }
  }

  static bool _jsonValuesEqual(Object? a, Object? b) {
    if (identical(a, b) || a == b) return true;
    try {
      return jsonEncode(a) == jsonEncode(b);
    } catch (e) {
      debugPrint('[BodockSafePrefs] json equality fallback: $e');
      return false;
    }
  }

  /// S3-03 / BDK-R42-02: Bidirectional, non-destructive generational merge
  /// between the R38/R39 `Bodock` product directory and canonical `Bo-dock`.
  ///
  /// - Refuses symlinks on either prefs file or their parent directories.
  /// - Quarantines corrupt files (`.corrupt-*`) while salvaging the healthy side.
  /// - When both files are valid and non-empty, compares OOBE completion,
  ///   profile timestamp, and file mtime so the newer generation wins conflicts
  ///   while preserving unique keys from the older file, guarded by an
  ///   idempotency marker (`splitMergedMtimeKey` / `splitMergedLengthKey`).
  static bool migrateSplitProductPrefsSync({
    String? canonicalPrefsPath,
    String? splitPrefsPath,
    DateTime Function()? now,
    bool writeRecoveryLog = true,
    String? recoveryLogPath,
  }) {
    final clock = now ?? () => DateTime.now().toUtc();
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
      final canonicalFile = File(canonicalPath);
      final splitFile = File(splitPath);
      if (_hasSymlinkInHierarchySync(canonicalPath) ||
          _hasSymlinkInHierarchySync(splitPath)) {
        return false;
      }
      if (!splitFile.existsSync()) return false;
      final splitBytes = splitFile.readAsBytesSync();
      final splitCorruption = inspectCorruptionReason(splitBytes);
      if (splitCorruption != null) {
        final ts = clock().toUtc();
        final backup = _tryQuarantineRenameSync(splitFile, ts);
        _recordEvent(
          BodockPrefsRecoveryEvent(
            timestamp: ts,
            filePath: splitPath,
            reason: 'split_$splitCorruption',
            backupPath: backup,
            byteLength: splitBytes.length,
          ),
          writeRecoveryLog: writeRecoveryLog,
          recoveryLogPath: recoveryLogPath,
        );
        return false;
      }
      final splitDecoded = jsonDecode(utf8.decode(splitBytes));
      if (splitDecoded is! Map) return false;
      final splitMap = Map<String, Object?>.from(splitDecoded);
      if (splitMap.isEmpty) return false;

      final splitMtime = splitFile.lastModifiedSync().toUtc();
      final splitMtimeMs = splitMtime.millisecondsSinceEpoch;
      final splitByteLen = splitBytes.length;

      Map<String, Object?>? canonicalMap;
      DateTime? canonicalMtime;
      if (canonicalFile.existsSync()) {
        final canonicalBytes = canonicalFile.readAsBytesSync();
        final canonicalCorruption = inspectCorruptionReason(canonicalBytes);
        if (canonicalCorruption == null) {
          final decoded = jsonDecode(utf8.decode(canonicalBytes));
          if (decoded is Map && decoded.isNotEmpty) {
            canonicalMap = Map<String, Object?>.from(decoded);
            canonicalMtime = canonicalFile.lastModifiedSync().toUtc();
          }
        } else {
          final ts = clock().toUtc();
          final backup = _tryQuarantineRenameSync(canonicalFile, ts);
          _recordEvent(
            BodockPrefsRecoveryEvent(
              timestamp: ts,
              filePath: canonicalPath,
              reason: 'canonical_$canonicalCorruption',
              backupPath: backup,
              byteLength: canonicalBytes.length,
            ),
            writeRecoveryLog: writeRecoveryLog,
            recoveryLogPath: recoveryLogPath,
          );
        }
      }

      if (canonicalMap == null || canonicalMap.isEmpty) {
        writeJsonAtomicSync(
          canonicalPath,
          utf8.decode(splitBytes, allowMalformed: false),
        );
        return true;
      }

      final prevMergedMtime = canonicalMap[splitMergedMtimeKey];
      final prevMergedLen = canonicalMap[splitMergedLengthKey];
      if (prevMergedMtime == splitMtimeMs && prevMergedLen == splitByteLen) {
        return false;
      }

      final splitIsNewer = _isSplitGenerationNewer(
        canonicalMap,
        splitMap,
        canonicalMtime ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        splitMtime,
      );
      final older = splitIsNewer ? canonicalMap : splitMap;
      final newer = splitIsNewer ? splitMap : canonicalMap;

      final merged = Map<String, Object?>.from(older)..addAll(newer);
      _mergeOobeProfileKey(merged, older, newer);
      var anyDataChanged = false;
      for (final entry in merged.entries) {
        if (entry.key == splitMergedMtimeKey ||
            entry.key == splitMergedLengthKey) {
          continue;
        }
        if (!canonicalMap.containsKey(entry.key) ||
            !_jsonValuesEqual(canonicalMap[entry.key], entry.value)) {
          anyDataChanged = true;
          break;
        }
      }
      if (!anyDataChanged) {
        if (prevMergedMtime != splitMtimeMs || prevMergedLen != splitByteLen) {
          final stamped = Map<String, Object?>.from(canonicalMap)
            ..[splitMergedMtimeKey] = splitMtimeMs
            ..[splitMergedLengthKey] = splitByteLen;
          writeJsonAtomicSync(canonicalPath, jsonEncode(stamped));
        }
        return false;
      }

      merged[splitMergedMtimeKey] = splitMtimeMs;
      merged[splitMergedLengthKey] = splitByteLen;
      writeJsonAtomicSync(canonicalPath, jsonEncode(merged));
      return true;
    } catch (e) {
      debugPrint('[BodockSafePrefs] migrateSplitProductPrefsSync error: $e');
      return false;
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
      final candidate = '$base-${i.toString().padLeft(3, '0')}';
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
      if (_hasSymlinkInHierarchySync(logPath)) return;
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
    if (_hasSymlinkInHierarchySync(filePath)) {
      debugPrint('[BodockSafePrefs] refusing validateAndQuarantineFileSync through symlink: $filePath');
      return null;
    }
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
      _pruneOldQuarantineFilesSync(file);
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
        _pruneOldQuarantineFilesSync(file);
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
        migrateSplitProductPrefsSync(
          canonicalPrefsPath: path,
          now: now,
          recoveryLogPath: recoveryLogPath,
        );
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
    if (_hasSymlinkInHierarchySync(filePath)) {
      throw const FileSystemException('Refusing atomic prefs write through symlink');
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
    final chainKey = _normalizeWriteChainKey(filePath);
    final prev = _writeChains[chainKey] ?? Future<void>.value();
    final completer = Completer<void>();
    late final Future<void> chain;
    chain = prev.catchError((Object err) {
      debugPrint('[BodockSafePrefs] prior write chain error ignored: $err');
    }).then((_) async {
      if (_hasSymlinkInHierarchySync(filePath)) {
        completer.completeError(
          const FileSystemException('Refusing atomic prefs write through symlink'),
        );
        if (identical(_writeChains[chainKey], chain)) {
          _writeChains.remove(chainKey);
        }
        return;
      }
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
        if (identical(_writeChains[chainKey], chain)) {
          _writeChains.remove(chainKey);
        }
      }
    });
    _writeChains[chainKey] = chain;
    return completer.future;
  }
}
