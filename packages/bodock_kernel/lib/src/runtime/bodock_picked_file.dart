import 'dart:typed_data';

/// Represents a local file selected by the user (e.g. via browser
/// `<input type="file">` or a native desktop file dialog).
class BodockPickedFile {
  const BodockPickedFile({
    required this.name,
    required this.bytes,
    this.path,
  });

  final String name;
  final Uint8List bytes;

  /// Original filesystem path when picked on desktop (Windows/macOS/Linux).
  /// Always `null` on Web where browsers do not expose local paths.
  final String? path;
}
