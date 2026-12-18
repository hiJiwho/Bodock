import 'dart:typed_data';

/// Represents a local file selected by the user (e.g. via browser `<input type="file">`).
class BodockPickedFile {
  const BodockPickedFile({
    required this.name,
    required this.bytes,
  });

  final String name;
  final Uint8List bytes;
}
