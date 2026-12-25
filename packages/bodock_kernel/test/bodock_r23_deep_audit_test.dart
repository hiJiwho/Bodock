import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib/src/runtime').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();
  final emptyCatchRe = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');

  group('BDK-R21-03: ALL files in packages/bodock_kernel/lib/src/runtime/ have 0 empty catches', () {
    test('every Dart file under src/runtime has 0 empty catch blocks', () {
      final runtimeDir = Directory(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/runtime',
      );
      final dartFiles = runtimeDir
          .listSync()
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
          offenders.add('${f.uri.pathSegments.last}: ${match.group(0)}');
        }
      }
      expect(offenders, isEmpty, reason: 'Empty catches remain: $offenders');
    });
  });
}
