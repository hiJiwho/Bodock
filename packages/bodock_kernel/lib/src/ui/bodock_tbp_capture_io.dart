import 'dart:io';
import 'dart:typed_data';

/// Saves a PNG capture of the TBP viewer to the system temporary directory
/// and returns the saved file path.
Future<String?> saveTbpCapturePng(Uint8List bytes, String fileName) async {
  final dir = Directory.systemTemp;
  final sep = Platform.pathSeparator;
  final target = File('${dir.path}$sep$fileName');
  await target.writeAsBytes(bytes, flush: true);
  return target.path;
}
