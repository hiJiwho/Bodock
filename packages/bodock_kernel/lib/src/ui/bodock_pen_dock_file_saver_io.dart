import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Desktop/mobile file saver for PenDock exports (PNG / SVG).
/// Saves to Downloads when available, falling back to documents or temp dir.
Future<String?> saveBodockPenExportFile({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
}) async {
  Directory? targetDir;
  try {
    targetDir = await getDownloadsDirectory();
  } catch (_) {}
  if (targetDir == null) {
    try {
      targetDir = await getApplicationDocumentsDirectory();
    } catch (_) {}
  }
  targetDir ??= Directory.systemTemp;

  if (!await targetDir.exists()) {
    await targetDir.create(recursive: true);
  }
  final sanitized = fileName
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
      .trim();
  final safeName = sanitized.isEmpty ? 'pendock_export' : sanitized;
  final sep = Platform.pathSeparator;
  final file = File('${targetDir.path}$sep$safeName');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}
