import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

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

  @visibleForTesting
  static Future<void> Function(String srcPath, String targetPath)?
      renameOverride;

  @visibleForTesting
  static Future<void> Function(String srcPath, String targetPath)? copyOverride;

  static int _writeSeq = 0;
  static Future<void> _writeQueue = Future<void>.value();

  static bool get isSupported => isEnabledOverride ?? Platform.isWindows;

  static String? _resolveFilePath() {
    final override = signalFilePathOverride;
    if (override != null && override.isNotEmpty) return override;
    if (!Platform.isWindows) return null;
    final appData = Platform.environment['APPDATA']?.trim();
    if (appData == null || appData.isEmpty) return null;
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
  }) {
    final next = _writeQueue.then(
      (_) => _writeInternal(
        connected: connected,
        senderId: senderId,
        cloudId: cloudId,
        teacherEmail: teacherEmail,
        teacherName: teacherName,
        ts: ts,
      ),
    );
    _writeQueue = next.catchError((_) {});
    return next;
  }

  static Future<void> _writeInternal({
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
    File? tmp;
    var renamed = false;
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
      final seq = ++_writeSeq;
      tmp = File(
        '$path.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}.$seq',
      );
      await tmp.writeAsString(jsonEncode(payload), flush: true);

      // Retry atomic rename briefly for transient Windows sharing locks
      // before falling back to direct copy.
      final renameFn =
          renameOverride ?? (src, dst) => File(src).rename(dst);
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          await renameFn(tmp.path, path);
          renamed = true;
          break;
        } catch (_) {
          if (attempt < 2) {
            await Future<void>.delayed(
              Duration(milliseconds: 20 * (attempt + 1)),
            );
          }
        }
      }
      if (!renamed) {
        if (FileSystemEntity.isLinkSync(path)) {
          throw const FileSystemException('Refusing to overwrite symlink target');
        }
        final copyFn = copyOverride ?? (src, dst) => File(src).copy(dst);
        await copyFn(tmp.path, path);
      }
    } catch (e) {
      debugPrint('[BodockCloudSessionSignal] write failed: $e');
    } finally {
      if (!renamed && tmp != null) {
        try {
          if (await tmp.exists()) {
            await tmp.delete();
          }
        } catch (e) {
          debugPrint('[BodockCloudSessionSignal] temp delete failed: $e');
        }
      }
    }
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
    } catch (e) {
      debugPrint('[BodockCloudSessionSignal] read failed: $e');
    }
    return null;
  }

  @visibleForTesting
  static void resetForTest() {
    signalFilePathOverride = null;
    isEnabledOverride = null;
    renameOverride = null;
    copyOverride = null;
  }
}
