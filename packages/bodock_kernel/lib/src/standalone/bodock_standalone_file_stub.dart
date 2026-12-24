import 'dart:typed_data';

/// Reads raw bytes from a local filesystem path (web stub).
Future<Uint8List> bodockReadLocalBdmFileBytes(String filePath) {
  throw UnsupportedError(
    'Local filesystem BDM loading is unavailable on Web: $filePath',
  );
}
