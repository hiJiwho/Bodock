import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

int _tbpCaptureTmpSeq = 0;

String _sanitizeTbpCaptureFileName(String raw) {
  final segments = raw
      .trim()
      .split(RegExp(r'[/\\]+'))
      .where((s) => s.isNotEmpty)
      .toList();
  final base = segments.isEmpty ? '' : segments.last;
  final cleaned = base
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
      .replaceAll(RegExp(r'[. ]+$'), '')
      .trim();
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return 'tbp_capture.png';
  }
  if (RegExp(
    r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?$',
    caseSensitive: false,
  ).hasMatch(cleaned)) {
    return '_$cleaned';
  }
  return cleaned;
}

/// Saves a PNG capture into [dir] using a sanitized filename and atomic
/// `.tmp` -> rename (with Windows copy fallback).
@visibleForTesting
Future<String> saveTbpCapturePngToDir(
  Uint8List bytes,
  String fileName,
  Directory dir,
) async {
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  final safeName = _sanitizeTbpCaptureFileName(fileName);
  final sep = Platform.pathSeparator;
  final target = File('${dir.path}$sep$safeName');
  final tmp = File('${target.path}.$pid.${++_tbpCaptureTmpSeq}.tmp');
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      await tmp.rename(target.path);
    } on FileSystemException {
      if (FileSystemEntity.isLinkSync(target.path)) {
        throw const FileSystemException('Refusing to overwrite symlink target');
      }
      await tmp.copy(target.path);
    }
  } finally {
    try {
      if (await tmp.exists()) {
        await tmp.delete();
      }
    } catch (err) {
      debugPrint('[BodockTbpCapture] suppressed error: $err');
    }
  }
  return target.path;
}

/// Saves a PNG capture of the TBP viewer to the system temporary directory
/// and returns the saved file path.
Future<String?> saveTbpCapturePng(Uint8List bytes, String fileName) {
  return saveTbpCapturePngToDir(bytes, fileName, Directory.systemTemp);
}
