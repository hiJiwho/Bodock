import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/src/ui/bodock_pen_dock_file_saver_io.dart';
import 'package:bodock_kernel/src/ui/bodock_tbp_capture_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Export & capture file saver hardening', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bodock_saver_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('saveTbpCapturePngToDir sanitizes path traversal and illegal chars',
        () async {
      final bytes = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
      final savedPath = await saveTbpCapturePngToDir(
        bytes,
        '../../bad:name*?.png.. ',
        tempDir,
      );

      final savedFile = File(savedPath);
      expect(savedFile.parent.path, equals(tempDir.path));
      expect(savedPath.contains('..'), isFalse);
      expect(await savedFile.readAsBytes(), equals(bytes));

      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('saveTbpCapturePngToDir falls back when filename is dot or traversal only',
        () async {
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      final savedDot = await saveTbpCapturePngToDir(bytes, '..', tempDir);
      expect(File(savedDot).parent.path, equals(tempDir.path));
      expect(
        savedDot.endsWith('${Platform.pathSeparator}tbp_capture.png'),
        isTrue,
      );
      expect(await File(savedDot).readAsBytes(), equals(bytes));
    });

    test('saveBodockPenExportFileToDir sanitizes dot/traversal names and writes atomically',
        () async {
      final bytes = Uint8List.fromList([10, 20, 30, 40]);

      final dotPath = await saveBodockPenExportFileToDir(
        bytes: bytes,
        fileName: '..',
        targetDir: tempDir,
      );
      expect(File(dotPath).parent.path, equals(tempDir.path));
      expect(
        dotPath.endsWith('${Platform.pathSeparator}pendock_export'),
        isTrue,
      );
      expect(await File(dotPath).readAsBytes(), equals(bytes));

      final travPath = await saveBodockPenExportFileToDir(
        bytes: bytes,
        fileName: r'..\..\evil:file?.png.',
        targetDir: tempDir,
      );
      expect(File(travPath).parent.path, equals(tempDir.path));
      expect(travPath.contains('..'), isFalse);
      expect(await File(travPath).readAsBytes(), equals(bytes));

      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('concurrent saves to same filename leave no .tmp files and valid bytes',
        () async {
      final payloads = List.generate(
        6,
        (i) => Uint8List.fromList(List.filled(128, i + 1)),
      );
      final paths = await Future.wait(
        payloads.map(
          (p) => saveTbpCapturePngToDir(p, 'capture.png', tempDir),
        ),
      );
      expect(paths.toSet().length, equals(1));
      final finalBytes = await File(paths.first).readAsBytes();
      expect(finalBytes.length, equals(128));
      expect(finalBytes.every((b) => b == finalBytes.first), isTrue);

      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });
}
