import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

/// Lightweight cross-process signal file on Windows so the HOME CloudDock
/// widget reflects OTP/QR approval or disconnect happening in a separate
/// `launcher3_app.exe --module=mod-cloud --bare=1` OS sub-window process.
///
/// SECURITY / ZERO-PERSISTENCE: Never writes access tokens or refresh tokens.
/// Only non-secret UI status metadata (`connected`, `cloudId`, `teacherEmail`,
/// `teacherName`, `senderId`, `ts`) is stored atomically.
class BodockCloudSessionSignal {
  @visibleForTesting
  static String? signalFilePathOverride;

  @visibleForTesting
  static bool? isEnabledOverride;

  static bool get isSupported => isEnabledOverride ?? Platform.isWindows;

  static String? _resolveFilePath() {
    final override = signalFilePathOverride;
    if (override != null && override.isNotEmpty) return override;
    if (!Platform.isWindows) return null;
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.trim().isEmpty) return null;
    return '$appData${Platform.pathSeparator}com.launcher3'
        '${Platform.pathSeparator}Bo-dock'
        '${Platform.pathSeparator}cloud_session_signal.json';
  }

  static Future<void> write({
    required bool connected,
    required String senderId,
    String? cloudId,
    String? teacherEmail,
    String? teacherName,
    int? ts,
  }) async {
    if (!isSupported) return;
    final path = _resolveFilePath();
    if (path == null || path.isEmpty) return;
    try {
      final target = File(path);
      final parent = target.parent;
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
      final payload = <String, dynamic>{
        'connected': connected,
        'senderId': senderId,
        if (connected && cloudId != null && cloudId.trim().isNotEmpty)
          'cloudId': cloudId.trim(),
        if (connected &&
            teacherEmail != null &&
            teacherEmail.trim().isNotEmpty)
          'teacherEmail': teacherEmail.trim(),
        if (connected && teacherName != null && teacherName.trim().isNotEmpty)
          'teacherName': teacherName.trim(),
        'ts': ts ?? DateTime.now().millisecondsSinceEpoch,
      };
      final tmp = File('$path.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}');
      await tmp.writeAsString(jsonEncode(payload), flush: true);
      try {
        await tmp.rename(path);
      } catch (_) {
        // Windows rename can occasionally fail if target is concurrently opened
        // for read; fall back to direct copy+delete.
        await tmp.copy(path);
        try {
          await tmp.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> read() async {
    if (!isSupported) return null;
    final path = _resolveFilePath();
    if (path == null || path.isEmpty) return null;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (_) {}
    return null;
  }

  @visibleForTesting
  static void resetForTest() {
    signalFilePathOverride = null;
    isEnabledOverride = null;
  }
}
