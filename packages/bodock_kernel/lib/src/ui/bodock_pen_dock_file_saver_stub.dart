import 'dart:typed_data';

/// Platform stub for saving exported PenDock bytes (PNG / SVG).
/// Returns the saved file path or downloaded filename, or `null` if unsupported.
Future<String?> saveBodockPenExportFile({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
}) async {
  return null;
}
