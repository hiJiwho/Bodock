import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib/src/services').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();
  final emptyCatchRe = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');

  group('BDK-R19-03: ALL files in packages/bodock_kernel/lib/src/services/ have 0 empty catches', () {
    test('every Dart file under src/services has 0 empty catch blocks', () {
      final servicesDir = Directory(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/services',
      );
      final dartFiles = servicesDir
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

  group('BDK-R20-01: document_tools_service.dart HWP COM finally cleanup', () {
    test('always quits HWP COM object in a finally block', () {
      final src = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/services/document_tools_service.dart',
      ).readAsStringSync();

      expect(src, contains(r'\$hwp = \$null'));
      expect(src, contains('} finally {'));
      expect(src, contains(r'if (\$hwp -ne \$null)'));
      expect(src, contains(r'\$hwp.Quit()'));
    });
  });
}
