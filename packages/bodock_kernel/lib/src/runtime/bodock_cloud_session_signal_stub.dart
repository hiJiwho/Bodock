import 'package:flutter/foundation.dart' show visibleForTesting;

/// Web/non-IO stub for Windows cross-process CloudDock session signaling.
class BodockCloudSessionSignal {
  @visibleForTesting
  static String? signalFilePathOverride;

  @visibleForTesting
  static bool? isEnabledOverride;

  @visibleForTesting
  static Future<void> Function(String srcPath, String targetPath)?
      renameOverride;

  @visibleForTesting
  static Future<void> Function(String srcPath, String targetPath)? copyOverride;

  static bool get isSupported => isEnabledOverride ?? false;

  static Future<void> write({
    required bool connected,
    required String senderId,
    String? cloudId,
    String? teacherEmail,
    String? teacherName,
    int? ts,
  }) async {}

  static Future<Map<String, dynamic>?> read() async => null;

  @visibleForTesting
  static void resetForTest() {
    signalFilePathOverride = null;
    isEnabledOverride = null;
    renameOverride = null;
    copyOverride = null;
  }
}
