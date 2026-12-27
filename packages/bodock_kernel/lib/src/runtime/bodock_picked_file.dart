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

/// Outcome status of a desktop file picker request (BDK-R52-02).
///
/// A plain `null` from a picker cannot tell "the user cancelled" apart from
/// "the picker could not run" (e.g. `zenity` not installed on Linux) or
/// "the selected file could not be read". Callers that need to tell the user
/// about a failure use [BodockLocalFilePickResult] instead of a bare `null`.
enum BodockLocalFilePickStatus {
  /// A file was picked and its bytes were read successfully.
  picked,

  /// The user dismissed the dialog without choosing a file.
  cancelled,

  /// The picker could not run at all (executable missing, Web, unsupported OS).
  unavailable,

  /// The picker ran but failed (non-zero exit, file missing, read error).
  failed,
}

/// Result of a desktop file picker request that keeps a user cancel separate
/// from a picker/read failure (BDK-R52-02).
class BodockLocalFilePickResult {
  const BodockLocalFilePickResult._({
    required this.status,
    this.file,
    this.message,
  });

  const BodockLocalFilePickResult.picked(BodockPickedFile file)
      : this._(status: BodockLocalFilePickStatus.picked, file: file);

  const BodockLocalFilePickResult.cancelled()
      : this._(status: BodockLocalFilePickStatus.cancelled);

  const BodockLocalFilePickResult.unavailable(String message)
      : this._(status: BodockLocalFilePickStatus.unavailable, message: message);

  const BodockLocalFilePickResult.failed(String message)
      : this._(status: BodockLocalFilePickStatus.failed, message: message);

  final BodockLocalFilePickStatus status;

  /// The picked file. Non-null only when [status] is
  /// [BodockLocalFilePickStatus.picked].
  final BodockPickedFile? file;

  /// Sanitized diagnostic message when [status] is
  /// [BodockLocalFilePickStatus.unavailable] or
  /// [BodockLocalFilePickStatus.failed]; `null` otherwise.
  final String? message;

  bool get isPicked => status == BodockLocalFilePickStatus.picked;

  bool get isCancelled => status == BodockLocalFilePickStatus.cancelled;

  bool get isFailure =>
      status == BodockLocalFilePickStatus.unavailable ||
      status == BodockLocalFilePickStatus.failed;
}
