import 'dart:io';
import 'dart:typed_data';

/// Reads raw bytes from a local filesystem `.BDM` file.
Future<Uint8List> bodockReadLocalBdmFileBytes(String filePath) async {
  final file = File(filePath);
  if (!await file.exists()) {
    throw FileSystemException('BDM file not found', filePath);
  }
  return file.readAsBytes();
}
