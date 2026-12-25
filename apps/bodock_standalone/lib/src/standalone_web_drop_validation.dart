/// Maximum allowed file size (64 MiB) for a drag-and-dropped local `.BDM` file.
const int kBodockMaxDroppedBdmBytes = 64 * 1024 * 1024;

/// Validates a drag-and-dropped local `.BDM` file's name and byte length
/// BEFORE reading its contents into memory.
///
/// Returns a user-facing Korean error message if invalid, or `null` when valid.
String? bodockValidateDroppedBdmFile({
  required String fileName,
  required int sizeBytes,
  int maxBytes = kBodockMaxDroppedBdmBytes,
}) {
  final trimmed = fileName.trim();
  if (trimmed.isEmpty ||
      trimmed.length > 255 ||
      trimmed.contains('..') ||
      trimmed.contains('/') ||
      trimmed.contains('\\') ||
      RegExp(r'[\x00-\x1F\x7F]').hasMatch(trimmed) ||
      !trimmed.toLowerCase().endsWith('.bdm')) {
    return '.flutter.BDM 또는 .web.BDM 파일만 드롭할 수 있습니다.';
  }
  if (sizeBytes <= 0) {
    return '드롭한 BDM 파일이 비어 있습니다.';
  }
  if (sizeBytes > maxBytes) {
    final limitMb = (maxBytes / (1024 * 1024)).toStringAsFixed(0);
    return 'BDM 파일 크기가 제한(${limitMb}MB)을 초과했습니다.';
  }
  return null;
}
