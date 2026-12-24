import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart' show VoidCallback;

export 'standalone_web_drop_validation.dart';

/// Whether browser window drag-and-drop for `.BDM` files is supported.
bool get bodockStandaloneSupportsWebDrop => false;

/// Registers browser window drag-and-drop listeners for `.BDM` files.
/// No-op on non-web platforms; returns a no-op dispose callback.
VoidCallback bodockStandaloneAttachWebDrop({
  required void Function(bool isDragging) onDragStateChanged,
  required void Function(BodockPickedFile file) onFileDropped,
  required void Function(String errorMessage) onDropError,
}) {
  return () {};
}
