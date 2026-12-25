import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:path_provider/path_provider.dart';

int _penExportTmpSeq = 0;

String _sanitizePenExportFileName(String raw) {
  final segments = raw
      .trim()
      .split(RegExp(r'[/\\]+'))
      .where((s) => s.isNotEmpty)
      .toList();
  final base = segments.isEmpty ? '' : segments.last;
  final cleaned = base
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F\x7F\u0080-\u009F\u202A-\u202E\u2066-\u2069]'), '_')
      .replaceAll(RegExp(r'[. ]+$'), '')
      .trim();
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return 'pendock_export';
  }
  if (RegExp(
    r'^(?:CON|PRN|AUX|NUL|COM[0-9\u00B9\u00B2\u00B3]|LPT[0-9\u00B9\u00B2\u00B3])(?:\s*(?:\..*)?)?$',
    caseSensitive: false,
  ).hasMatch(cleaned)) {
    return '_$cleaned';
  }
  return cleaned;
}

/// Saves PenDock export bytes into [targetDir] using a sanitized filename and
/// atomic `.tmp` -> rename (with Windows copy fallback).
@visibleForTesting
Future<String> saveBodockPenExportFileToDir({
  required Uint8List bytes,
  required String fileName,
  required Directory targetDir,
}) async {
  if (!await targetDir.exists()) {
    await targetDir.create(recursive: true);
  }
  final safeName = _sanitizePenExportFileName(fileName);
  final sep = Platform.pathSeparator;
  final file = File('${targetDir.path}$sep$safeName');
  if (FileSystemEntity.isLinkSync(file.path)) {
    throw const FileSystemException('Refusing to overwrite symlink target');
  }
  final tmp = File('${file.path}.$pid.${++_penExportTmpSeq}.tmp');
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      await tmp.rename(file.path);
    } on FileSystemException {
      if (FileSystemEntity.isLinkSync(file.path)) {
        throw const FileSystemException('Refusing to overwrite symlink target');
      }
      await tmp.copy(file.path);
    }
  } finally {
    try {
      if (await tmp.exists()) {
        await tmp.delete();
      }
    } catch (err) {
      debugPrint('[BodockPenDockFileSaver] suppressed error: $err');
    }
  }
  return file.path;
}

/// Desktop/mobile file saver for PenDock exports.
/// Saves to Downloads when available, falling back to documents or temp dir.
Future<String?> saveBodockPenExportFile({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
}) async {
  Directory? targetDir;
  try {
    targetDir = await getDownloadsDirectory();
  } catch (err) {
    debugPrint('[BodockPenDockFileSaver] suppressed error: $err');
  }
  if (targetDir == null) {
    try {
      targetDir = await getApplicationDocumentsDirectory();
    } catch (err) {
      debugPrint('[BodockPenDockFileSaver] suppressed error: $err');
    }
  }
  targetDir ??= Directory.systemTemp;

  return saveBodockPenExportFileToDir(
    bytes: bytes,
    fileName: fileName,
    targetDir: targetDir,
  );
}
