import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

/// Diagnostic file + debugPrint logger for TBP viewer close, WebView2 dispose,
/// and sub-window Escape/close paths.
///
/// Writes to `%APPDATA%\com.launcher3\Bo-dock\tbp_close_diag.log` on Windows
/// (or [logFilePathOverride] in tests) with timestamp, PID, event, and details
/// so real-device logs unambiguously separate native crashes from Dart close
/// calls.
class BodockTbpCloseDiag {
  @visibleForTesting
  static String? logFilePathOverride;

  static String? _resolveLogPath() {
    final override = logFilePathOverride;
    if (override != null && override.isNotEmpty) return override;
    if (!Platform.isWindows) return null;
    final appData = Platform.environment['APPDATA']?.trim();
    if (appData == null || appData.isEmpty) return null;
    return '$appData${Platform.pathSeparator}com.launcher3'
        '${Platform.pathSeparator}Bo-dock'
        '${Platform.pathSeparator}tbp_close_diag.log';
  }

  static void log(String event, [String details = '']) {
    final ts = DateTime.now().toIso8601String();
    final line = details.isEmpty
        ? '$ts pid=$pid $event'
        : '$ts pid=$pid $event $details';
    debugPrint('[TbpCloseDiag] $line');
    final path = _resolveLogPath();
    if (path == null || path.isEmpty) return;
    try {
      if (FileSystemEntity.isLinkSync(path)) return;
      final file = File(path);
      final parent = file.parent;
      if (!parent.existsSync()) {
        parent.createSync(recursive: true);
      }
      final mode =
          file.existsSync() && file.lengthSync() > 2 * 1024 * 1024
              ? FileMode.write
              : FileMode.append;
      file.writeAsStringSync('$line\n', mode: mode, flush: true);
    } catch (err) {
      debugPrint('[BodockTbpCloseDiag] suppressed error: $err');
    }
  }

  @visibleForTesting
  static void resetForTest() {
    logFilePathOverride = null;
  }
}
