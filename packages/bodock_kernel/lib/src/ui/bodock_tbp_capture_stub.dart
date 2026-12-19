import 'dart:typed_data';

/// Saves a PNG capture of the TBP viewer when running on a platform with
/// local filesystem access; returns `null` on Web.
Future<String?> saveTbpCapturePng(Uint8List bytes, String fileName) async {
  return null;
}
