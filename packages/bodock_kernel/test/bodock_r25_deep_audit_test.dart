import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib').existsSync() &&
        Directory('${dir.path}/hosting').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();
  final emptyCatchRe = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');

  group('BDK-R17-02 milestone: zero empty catch blocks across ALL of packages/bodock_kernel/lib/', () {
    test('every Dart file under packages/bodock_kernel/lib/ has 0 empty catch blocks', () {
      final libDir = Directory('${repoRoot.path}/packages/bodock_kernel/lib');
      final dartFiles = libDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

      expect(dartFiles, isNotEmpty);
      final offenders = <String>[];
      for (final f in dartFiles) {
        final src = f.readAsStringSync();
        final match = emptyCatchRe.firstMatch(src);
        if (match != null) {
          offenders.add('${f.path.replaceFirst(repoRoot.path, '')}: ${match.group(0)}');
        }
      }
      expect(offenders, isEmpty, reason: 'Empty catches remain: $offenders');
    });

    test('JS strings inside TBP files do not leak Dart debugPrint calls', () {
      final dhash = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/ui/bodock_tbp_dhash_engine.dart',
      ).readAsStringSync();
      expect(dhash, contains("console.debug('[tbp-dhash] skipped:', err);"));
      expect(dhash, contains("debugPrint('[BodockTbpDhash] suppressed error:"));

      final viewer = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart',
      ).readAsStringSync();
      expect(viewer, contains("console.debug('[tbp-esc] skipped:', err);"));
      expect(viewer, contains("debugPrint('[BodockTbpViewer] suppressed error:"));
    });
  });
}
