import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

/// Web/non-IO stub for TBP close / sub-window Esc diagnostic logging.
class BodockTbpCloseDiag {
  @visibleForTesting
  static String? logFilePathOverride;

  static void log(String event, [String details = '']) {
    final ts = DateTime.now().toIso8601String();
    final line = details.isEmpty
        ? '$ts [TbpCloseDiag] $event'
        : '$ts [TbpCloseDiag] $event $details';
    debugPrint(line);
  }

  @visibleForTesting
  static void resetForTest() {
    logFilePathOverride = null;
  }
}
