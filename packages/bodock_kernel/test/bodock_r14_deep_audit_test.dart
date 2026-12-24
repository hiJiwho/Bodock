import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib/src/standalone')
        .existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  group('BDK-R13-01: zero empty catch (_) {} in bodock_kernel/lib/src/standalone', () {
    test('all Dart files under lib/src/standalone have 0 empty catch (_) {} blocks', () {
      final dir =
          Directory('${repoRoot.path}/packages/bodock_kernel/lib/src/standalone');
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

    test('standalone runtime and host APIs emit debugPrint diagnostics', () {
      final runtimeSrc = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/standalone/bodock_standalone_runtime.dart',
      ).readAsStringSync();
      final hostApiSrc = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/standalone/bodock_host_api.dart',
      ).readAsStringSync();
      final standaloneHostSrc = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/standalone/bodock_standalone_host_api.dart',
      ).readAsStringSync();

      expect(runtimeSrc, contains('[BodockStandaloneRuntime] External open error:'));
      expect(hostApiSrc, contains('[BodockHostApi] Failed to decode IPC payload JSON:'));
      expect(standaloneHostSrc, contains('[BodockStandaloneHostApi] loadSidecar error:'));
      expect(standaloneHostSrc, contains('[BodockStandaloneHostApi] saveSidecar error:'));
    });
  });
}
