import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:path_provider/path_provider.dart';

bool get supportsDirectFileSave => true;

int _backupTmpSeq = 0;

String _sanitizeBackupFileName(String raw) {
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
    return 'bodock_backup.json';
  }
  if (RegExp(
    r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?$',
    caseSensitive: false,
  ).hasMatch(cleaned)) {
    return '_$cleaned';
  }
  return cleaned;
}

/// Saves backup content into [targetDir] using a sanitized filename and
/// atomic `.tmp` -> rename (with Windows copy fallback).
@visibleForTesting
Future<String> saveBackupFileToDir({
  required String filename,
  required String content,
  required Directory targetDir,
}) async {
  if (!await targetDir.exists()) {
    await targetDir.create(recursive: true);
  }
  final safeName = _sanitizeBackupFileName(filename);
  final file = File('${targetDir.path}${Platform.pathSeparator}$safeName');
  final tmp = File('${file.path}.$pid.${++_backupTmpSeq}.tmp');
  try {
    await tmp.writeAsString(content, flush: true);
    try {
      await tmp.rename(file.path);
    } on FileSystemException {
      if (await FileSystemEntity.isLink(file.path)) {
        throw FileSystemException(
          'Refusing to overwrite symbolic link',
          file.path,
        );
      }
      await tmp.copy(file.path);
    }
  } finally {
    try {
      if (await tmp.exists()) {
        await tmp.delete();
      }
    } catch (e) {
      debugPrint('[BodockBackupIo] Failed to remove temp backup ${tmp.path}: $e');
    }
  }
  return file.path;
}

Future<String?> saveBackupFile({
  required String filename,
  required String content,
}) async {
  Directory? targetDir;
  try {
    targetDir = await getDownloadsDirectory();
  } catch (_) {
    targetDir = null;
  }
  if (targetDir == null) {
    try {
      targetDir = await getApplicationDocumentsDirectory();
    } catch (_) {
      targetDir = null;
    }
  }
  targetDir ??= Directory.systemTemp;

  return saveBackupFileToDir(
    filename: filename,
    content: content,
    targetDir: targetDir,
  );
}
