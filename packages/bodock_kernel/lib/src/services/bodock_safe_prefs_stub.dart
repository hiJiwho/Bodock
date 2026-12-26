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

/// Web / non-IO stub for [BodockSafePrefsGuard].
class BodockSafePrefsGuard {
  static bool hasSymlinkInHierarchySync(String filePath) => false;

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

  static BodockPrefsRecoveryEvent? get lastRecovery => _lastRecovery;

  static List<BodockPrefsRecoveryEvent> get recoveryHistory =>
      List<BodockPrefsRecoveryEvent>.unmodifiable(_recoveryHistory);

  @visibleForTesting
  static void clearDiagnosticsForTesting() {
    _lastRecovery = null;
    _recoveryHistory.clear();
  }

  static String? resolveDefaultWindowsPrefsPath({
    Map<String, String>? envOverride,
    bool forceWindows = false,
    String productDir = defaultProductDir,
  }) =>
      null;

  static const String splitMergedMtimeKey =
      'flutter.bodock_split_prefs_merged_mtime_ms';
  static const String splitMergedLengthKey =
      'flutter.bodock_split_prefs_merged_len';

  static bool migrateSplitProductPrefsSync({
    String? canonicalPrefsPath,
    String? splitPrefsPath,
    DateTime Function()? now,
    bool writeRecoveryLog = true,
    String? recoveryLogPath,
  }) =>
      false;

  static String? inspectCorruptionReason(List<int> bytes) => null;

  static BodockPrefsRecoveryEvent? validateAndQuarantineFileSync(
    String filePath, {
    DateTime Function()? now,
    bool writeRecoveryLog = true,
    String? recoveryLogPath,
  }) =>
      null;

  static Future<BodockPrefsRecoveryEvent?> validateAndQuarantineFile(
    String filePath, {
    DateTime Function()? now,
    bool writeRecoveryLog = true,
    String? recoveryLogPath,
  }) async =>
      null;

  static BodockPrefsRecoveryEvent? ensureHealthyStartupPrefsSync({
    String? prefsPathOverride,
    String? recoveryLogPath,
    DateTime Function()? now,
  }) =>
      null;

  static Future<BodockPrefsRecoveryEvent?> ensureHealthyStartupPrefs({
    String? prefsPathOverride,
    String? recoveryLogPath,
    DateTime Function()? now,
  }) async =>
      null;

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
    _lastRecovery = event;
    _recoveryHistory.add(event);
    debugPrint(event.toLogLine());
  }

  static Future<SharedPreferences?> safeGetInstance({
    Future<SharedPreferences> Function()? getter,
    String? prefsPathOverride,
    String? recoveryLogPath,
    DateTime Function()? now,
  }) async {
    try {
      return await (getter ?? SharedPreferences.getInstance)();
    } catch (e) {
      recordInitFailure(
        filePath: prefsPathOverride ?? defaultPrefsFileName,
        error: e,
        now: now,
      );
      return null;
    }
  }

  static void writeJsonAtomicSync(
    String filePath,
    String jsonContent,
  ) {
    throw UnsupportedError('Atomic file write is not supported on this platform.');
  }

  static Future<void> writeJsonAtomic(
    String filePath,
    String jsonContent,
  ) async {
    throw UnsupportedError('Atomic file write is not supported on this platform.');
  }
}
