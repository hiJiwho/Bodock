import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

bool get supportsDirectFileSave => true;

@visibleForTesting
Future<Directory> Function()? backupDirectoryOverrideForTest;

String _sanitizeBackupFilename(String rawFilename) {
  final trimmed = rawFilename.trim();
  if (trimmed.isEmpty) {
    throw ArgumentError.value(rawFilename, 'filename', 'must not be empty');
  }
  final segments = trimmed.split(RegExp(r'[/\\]+'));
  final base = segments.last.trim();
  if (base.isEmpty || base == '.' || base == '..') {
    throw ArgumentError.value(rawFilename, 'filename', 'invalid backup filename');
  }
  return base;
}

Future<String?> saveBackupFile({
  required String filename,
  required String content,
}) async {
  final safeName = _sanitizeBackupFilename(filename);
  Directory? targetDir;
  if (backupDirectoryOverrideForTest != null) {
    targetDir = await backupDirectoryOverrideForTest!();
  } else {
    try {
      targetDir = await getDownloadsDirectory();
    } catch (_) {
      targetDir = null;
    }
    targetDir ??= await getApplicationDocumentsDirectory();
  }
  if (!await targetDir.exists()) {
    await targetDir.create(recursive: true);
  }

  final filePath = '${targetDir.path}${Platform.pathSeparator}$safeName';
  final tmpFile = File(
    '$filePath.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
  );
  try {
    await tmpFile.writeAsString(content, flush: true);
    try {
      await tmpFile.rename(filePath);
    } on FileSystemException {
      // On Windows, File.rename can fail if destination already exists.
      final dest = File(filePath);
      if (await dest.exists()) {
        await dest.delete();
      }
      await tmpFile.rename(filePath);
    }
    return filePath;
  } catch (_) {
    try {
      if (await tmpFile.exists()) {
        await tmpFile.delete();
      }
    } catch (_) {}
    rethrow;
  }
}
