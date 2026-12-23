import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/src/services/bodock_tbp_storage_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'save/load TBP stroke sanitizes traversal and invalid chars in classId so files stay inside PEN/',
    () async {
      final root = await Directory.systemTemp.createTemp('bodock_tbp_pen_');
      addTearDown(() => root.delete(recursive: true));

      const maliciousClassId = '../../outside:class*1';
      const dHash = 'abc123def456';
      const payload = '{"strokes":[{"points":[[1,2]]}]}';

      await saveTbpStrokeJsonStorageImpl(
        tbpFolderPath: root.path,
        dHash: dHash,
        classId: maliciousClassId,
        strokeJson: payload,
      );

      final penDir = Directory('${root.path}/PEN');
      expect(penDir.existsSync(), isTrue);
      final penFiles = penDir.listSync().whereType<File>().toList();
      expect(penFiles, hasLength(1));
      expect(penFiles.first.path.startsWith(penDir.path), isTrue);
      expect(penFiles.first.path, isNot(contains('..')));

      final loaded = await loadTbpStrokeJsonStorageImpl(
        tbpFolderPath: root.path,
        dHash: dHash,
        classId: maliciousClassId,
      );
      expect(loaded, payload);
    },
  );

  test(
    'packageBstTbpStorageImpl writes archive atomically, excludes self and temp files, and does not follow symlinks',
    () async {
      final srcDir = await Directory.systemTemp.createTemp('bodock_tbp_pkg_');
      final externalDir =
          await Directory.systemTemp.createTemp('bodock_tbp_ext_');
      addTearDown(() async {
        await srcDir.delete(recursive: true);
        await externalDir.delete(recursive: true);
      });

      await File('${srcDir.path}/config.json').writeAsString('{"title":"T"}');
      await File('${srcDir.path}/stale.tmp').writeAsString('ignore');
      final externalSecret = File('${externalDir.path}/secret.txt');
      await externalSecret.writeAsString('do-not-pack');

      // Symlink pointing outside sourceDir (skip if platform disallows symlinks).
      try {
        Link('${srcDir.path}/ext_link').createSync(externalDir.path);
      } catch (_) {}

      // Place output archive inside srcDir to verify self-exclusion.
      final outPath = '${srcDir.path}/bundle.bsttbp';
      // Pre-create an existing file so atomic overwrite is also exercised.
      await File(outPath).writeAsString('old-corrupt-content');

      final ok = await packageBstTbpStorageImpl(
        sourceFolderPath: srcDir.path,
        outputBstTbpPath: outPath,
      );
      expect(ok, isTrue);

      final outFile = File(outPath);
      expect(outFile.existsSync(), isTrue);

      // No leftover .tmp files next to the output archive.
      final leftoverTmps = srcDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('bundle.bsttbp.'))
          .toList();
      expect(leftoverTmps, isEmpty);

      final decoded = ZipDecoder().decodeBytes(outFile.readAsBytesSync());
      final names = decoded.files.map((f) => f.name).toSet();
      expect(names, contains('config.json'));
      expect(names, isNot(contains('bundle.bsttbp')));
      expect(names, isNot(contains('stale.tmp')));
      expect(names.any((n) => n.contains('secret.txt')), isFalse);
    },
  );
}
