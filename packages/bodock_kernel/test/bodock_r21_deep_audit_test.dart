import 'dart:io';

import 'package:bodock_kernel/src/runtime/bodock_web_widget_bridge_helpers.dart';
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

  group('BDK-R21-01: sdk.storage.clear() isolates deletions to module prefix', () {
    test('does not call unscoped safeStorage.clear()', () {
      final injected = bodockInjectWebWidgetHtmlPrelude(
        html: '<html><head></head><body>ok</body></html>',
        moduleId: 'mod-alpha',
      );
      expect(injected, isNot(contains('safeStorage.clear()')));
      expect(injected, contains('key.indexOf(prefix) === 0'));
      expect(injected, contains('memKeys[m].indexOf(prefix) === 0'));
    });
  });

  group('BDK-R21-02: audited runtime files have 0 empty catch blocks', () {
    const zeroEmptyCatchFiles = [
      'packages/bodock_kernel/lib/src/runtime/bodock_cloud_session_signal_io.dart',
      'packages/bodock_kernel/lib/src/runtime/bodock_module_view.dart',
      'packages/bodock_kernel/lib/src/runtime/bodock_native_window_launcher_io.dart',
      'packages/bodock_kernel/lib/src/runtime/bodock_web_platform_stub.dart',
      'packages/bodock_kernel/lib/src/runtime/bodock_web_widget_bridge_helpers.dart',
    ];

    for (final relPath in zeroEmptyCatchFiles) {
      test('$relPath has 0 empty catch blocks', () {
        final src = File('${repoRoot.path}/$relPath').readAsStringSync();
        final match = emptyCatchRe.firstMatch(src);
        expect(
          match,
          isNull,
          reason: '$relPath still contains empty catch: ${match?.group(0)}',
        );
      });
    }
  });
}
