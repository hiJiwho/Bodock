import 'dart:io';

import 'package:bodock_kernel/src/services/bodock_backup_io_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('bodock_backup_io_test_');
    backupDirectoryOverrideForTest = () async => tempDir;
  });

  tearDown(() async {
    backupDirectoryOverrideForTest = null;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('saveBackupFile writes atomically without leaving .tmp files and overwrites cleanly',
      () async {
    final p1 = await saveBackupFile(
      filename: 'classroom_backup.json',
      content: '{"v":1}',
    );
    expect(p1, isNotNull);
    expect(await File(p1!).readAsString(), '{"v":1}');

    final p2 = await saveBackupFile(
      filename: 'classroom_backup.json',
      content: '{"v":2}',
    );
    expect(p2, p1);
    expect(await File(p2!).readAsString(), '{"v":2}');

    final remaining = tempDir.listSync().map((e) => e.path).toList();
    expect(remaining.where((p) => p.endsWith('.tmp')), isEmpty);
  });

  test('saveBackupFile strips path separators and rejects invalid filenames', () async {
    final saved = await saveBackupFile(
      filename: '../../nested/escape.json',
      content: 'safe',
    );
    expect(saved, '${tempDir.path}${Platform.pathSeparator}escape.json');
    expect(await File(saved!).readAsString(), 'safe');

    await expectLater(
      () => saveBackupFile(filename: '   ', content: 'x'),
      throwsArgumentError,
    );
    await expectLater(
      () => saveBackupFile(filename: '..', content: 'x'),
      throwsArgumentError,
    );
  });
}
