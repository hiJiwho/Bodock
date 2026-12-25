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

  group('BDK-R22-01 & BDK-R22-02: bodock_web_platform_web.dart hardening', () {
    test('fails closed on missing srcdoc iframe contentWindow and tracks registered iframes', () {
      final src = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/runtime/bodock_web_platform_web.dart',
      ).readAsStringSync();

      expect(src, contains('_registeredSrcdocIframes[_safeViewId] = iframe;'));
      expect(
        src,
        contains('if (targetWindow == null || event.source != targetWindow)'),
      );
      expect(
        src,
        isNot(contains('if (targetWindow != null && event.source != targetWindow)')),
      );
    });

    test('has 0 empty catch blocks', () {
      final src = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/runtime/bodock_web_platform_web.dart',
      ).readAsStringSync();
      final match = emptyCatchRe.firstMatch(src);
      expect(
        match,
        isNull,
        reason: 'bodock_web_platform_web.dart still contains empty catch: ${match?.group(0)}',
      );
    });
  });
}
