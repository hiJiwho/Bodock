import 'dart:io';

import 'package:path_provider/path_provider.dart';

bool get supportsDirectFileSave => true;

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
  targetDir ??= await getApplicationDocumentsDirectory();
  final file = File('${targetDir.path}${Platform.pathSeparator}$filename');
  await file.writeAsString(content);
  return file.path;
}
