import 'dart:io';

import 'package:bodock_kernel/src/services/bodock_backup_io_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('bodock_backup_io_io hardening', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bodock_backup_io_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('sanitizes path traversal and illegal Windows characters', () async {
      final savedPath = await saveBackupFileToDir(
        filename: r'../../evil:backup*?.json.. ',
        content: '{"version":1}',
        targetDir: tempDir,
      );

      final file = File(savedPath);
      expect(file.parent.path, equals(tempDir.path));
      expect(savedPath.contains('..'), isFalse);
      expect(await file.readAsString(), equals('{"version":1}'));

      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('falls back to safe default name when filename is dot or empty',
        () async {
      final savedPath = await saveBackupFileToDir(
        filename: '..',
        content: '{"ok":true}',
        targetDir: tempDir,
      );

      expect(File(savedPath).parent.path, equals(tempDir.path));
      expect(
        savedPath.endsWith('${Platform.pathSeparator}bodock_backup.json'),
        isTrue,
      );
      expect(await File(savedPath).readAsString(), equals('{"ok":true}'));
    });

    test('creates missing target directory and handles concurrent saves atomically',
        () async {
      final nestedDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}nested_backups',
      );
      final payloads = List.generate(6, (i) => '{"seq":$i}');
      final paths = await Future.wait(
        payloads.map(
          (body) => saveBackupFileToDir(
            filename: 'backup.json',
            content: body,
            targetDir: nestedDir,
          ),
        ),
      );

      expect(paths.toSet().length, equals(1));
      final finalContent = await File(paths.first).readAsString();
      expect(payloads, contains(finalContent));

      final leftovers = nestedDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });
}
