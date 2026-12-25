// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:html' as html;
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart' show VoidCallback, debugPrint;

import 'standalone_web_drop_validation.dart';

export 'standalone_web_drop_validation.dart';

/// Whether browser window drag-and-drop for `.BDM` files is supported.
bool get bodockStandaloneSupportsWebDrop => true;

/// Registers browser window drag-and-drop listeners for `.BDM` files.
///
/// Validates extension (`.bdm`) and size (`<= 64 MiB`) BEFORE reading bytes
/// with `FileReader.readAsArrayBuffer` to prevent huge-file memory spikes.
/// Returns a dispose callback that cancels all DOM event subscriptions.
VoidCallback bodockStandaloneAttachWebDrop({
  required void Function(bool isDragging) onDragStateChanged,
  required void Function(BodockPickedFile file) onFileDropped,
  required void Function(String errorMessage) onDropError,
}) {
  var dragDepth = 0;

  void Function()? cancelActiveRead;
  final dragEnterSub = html.window.onDragEnter.listen((html.MouseEvent event) {
    event.preventDefault();
    dragDepth++;
    if (dragDepth == 1) {
      onDragStateChanged(true);
    }
  });

  final dragOverSub = html.window.onDragOver.listen((html.MouseEvent event) {
    event.preventDefault();
    try {
      event.dataTransfer.dropEffect = 'copy';
    } catch (e) {
      debugPrint('[BodockStandalone] Failed to set drag dropEffect: ${BodockErrorSanitizer.sanitize(e)}');
    }
  });

  final dragLeaveSub = html.window.onDragLeave.listen((html.MouseEvent event) {
    event.preventDefault();
    dragDepth = dragDepth > 0 ? dragDepth - 1 : 0;
    if (dragDepth == 0) {
      onDragStateChanged(false);
    }
  });

  final dropSub = html.window.onDrop.listen((html.MouseEvent event) {
    event.preventDefault();
    dragDepth = 0;
    onDragStateChanged(false);

    final files = event.dataTransfer.files;
    if (files == null || files.isEmpty) {
      return;
    }
    final file = files.first;
    final validationError = bodockValidateDroppedBdmFile(
      fileName: file.name,
      sizeBytes: file.size,
    );
    if (validationError != null) {
      onDropError(validationError);
      return;
    }

    cancelActiveRead?.call();
    final reader = html.FileReader();
    var settled = false;
    StreamSubscription<html.ProgressEvent>? errorSub;
    StreamSubscription<html.ProgressEvent>? abortSub;
    StreamSubscription<html.ProgressEvent>? loadEndSub;

    void settle(void Function() callback) {
      if (settled) return;
      settled = true;
      cancelActiveRead = null;
      unawaited(errorSub?.cancel());
      unawaited(abortSub?.cancel());
      unawaited(loadEndSub?.cancel());
      callback();
    }
    cancelActiveRead = () {
      if (settled) return;
      settled = true;
      cancelActiveRead = null;
      unawaited(errorSub?.cancel());
      unawaited(abortSub?.cancel());
      unawaited(loadEndSub?.cancel());
      try {
        reader.abort();
      } catch (e) {
        debugPrint('[BodockStandalone] FileReader abort error: ${BodockErrorSanitizer.sanitize(e)}');
      }
    };

    errorSub = reader.onError.listen((_) {
      settle(() => onDropError('드롭한 BDM 파일을 읽지 못했습니다.'));
    });
    abortSub = reader.onAbort.listen((_) {
      settle(() => onDropError('드롭한 BDM 파일 읽기가 중단되었습니다.'));
    });
    loadEndSub = reader.onLoadEnd.listen((_) {
      settle(() {
        final result = reader.result;
        Uint8List? bytes;
        if (result is ByteBuffer) {
          bytes = result.asUint8List();
        } else if (result is Uint8List) {
          bytes = result;
        } else if (result is List<int>) {
          bytes = Uint8List.fromList(result);
        }
        if (bytes == null || bytes.isEmpty) {
          onDropError('드롭한 BDM 파일이 비어 있습니다.');
          return;
        }
        if (bytes.length > kBodockMaxDroppedBdmBytes) {
          onDropError('BDM 파일 크기가 제한(64MB)을 초과했습니다.');
          return;
        }
        onFileDropped(BodockPickedFile(name: file.name, bytes: bytes));
      });
    });
    reader.readAsArrayBuffer(file);
  });

  return () {
    cancelActiveRead?.call();
    unawaited(dragEnterSub.cancel());
    unawaited(dragOverSub.cancel());
    unawaited(dragLeaveSub.cancel());
    unawaited(dropSub.cancel());
  };
}
