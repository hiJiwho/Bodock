import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/hosting/bdm').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();
  final emptyCatchRe = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');

  group('BDK-R17-01: all remaining hosting files have zero empty catch blocks', () {
    const zeroEmptyCatchFiles = [
      'hosting/install/install.ps1',
      'hosting/install/app.js',
      'hosting/bodock/web-modules/msgdock/index.html',
      'hosting/bodock/web-modules/meal/index.html',
      'hosting/bdm/index.html',
      'hosting/bodock/join/index.html',
      'hosting/bdo/index.html',
      'hosting/bdo/pdf-pen/index.html',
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

  group('BDK-R18-01: hosting/bdm/index.html stability guards', () {
    test('uses safeDecodePathSegment, cleans up pendock window listeners, and guards beep cleanup', () {
      final src = File('${repoRoot.path}/hosting/bdm/index.html').readAsStringSync();

      expect(src, contains('function safeDecodePathSegment('));
      expect(src, contains("safeDecodePathSegment(parts[1], 'cloud')"));
      expect(src, contains("safeDecodePathSegment(parts[1], 'auth')"));
      expect(src, contains('let cleanupPendockListeners = null;'));
      expect(src, contains("window.removeEventListener('mouseup', end);"));
      expect(src, contains("window.removeEventListener('touchend', end);"));
      expect(src, contains('[bdm] beep cleanup skipped:'));
    });
  });
}
