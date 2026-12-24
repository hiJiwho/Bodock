import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/apps/bodock_standalone/lib').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  group('BDK-R14-01: zero empty catch (_) {} in apps/bodock_standalone/lib', () {
    test('all Dart files under apps/bodock_standalone/lib have 0 empty catch (_) {} blocks', () {
      final dir = Directory('${repoRoot.path}/apps/bodock_standalone/lib');
      final dartFiles = dir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

      expect(dartFiles, isNotEmpty);

      final emptyCatchRe = RegExp(r'catch\s*\(_\)\s*\{\s*\}');
      final offenders = <String>[];
      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        if (emptyCatchRe.hasMatch(content)) {
          offenders.add(file.path);
        }
      }

      expect(
        offenders,
        isEmpty,
        reason: 'Found empty catch (_) {} blocks in: ${offenders.join(', ')}',
      );
    });

    test('apps/bodock_standalone/lib emits debugPrint diagnostics on caught errors', () {
      final mainSrc = File(
        '${repoRoot.path}/apps/bodock_standalone/lib/main.dart',
      ).readAsStringSync();
      final recentStoreSrc = File(
        '${repoRoot.path}/apps/bodock_standalone/lib/src/standalone_recent_store.dart',
      ).readAsStringSync();
      final webDropSrc = File(
        '${repoRoot.path}/apps/bodock_standalone/lib/src/standalone_web_drop_web.dart',
      ).readAsStringSync();

      expect(
        mainSrc,
        contains('[BodockStandalone] Failed to parse remote BDM URI:'),
      );
      expect(
        recentStoreSrc,
        contains('[BodockStandalone] Failed to clear recent BDMs:'),
      );
      expect(
        recentStoreSrc,
        contains('[BodockStandalone] Failed to save recent BDMs:'),
      );
      expect(
        webDropSrc,
        contains('[BodockStandalone] Failed to set drag dropEffect:'),
      );
    });
  });
}
