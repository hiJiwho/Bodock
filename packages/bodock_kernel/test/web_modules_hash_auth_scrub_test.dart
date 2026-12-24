import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/hosting/bodock/web-modules').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  group('Web modules hash auth token & URL scrubbing hardening', () {
    for (final relPath in [
      'hosting/bodock/web-modules/meal/index.html',
      'hosting/bodock/web-modules/msgdock/index.html',
    ]) {
      test('$relPath reads hash tokens, scrubs sensitive URL params, and validates RTDB keys', () {
        final html = File('${repoRoot.path}/$relPath').readAsStringSync();

        expect(html, contains("const hashParams = new URLSearchParams((location.hash || '').replace(/^#/, ''));"));
        expect(html, contains('function scrubSensitiveUrlParams()'));
        expect(html, contains('history.replaceState(null, \'\', cleanUrl)'));
        expect(html, contains('const fromHash ='));
        expect(html, contains('const incoming = fromHash || fromQuery;'));
        expect(html, contains('INVALID_RTDB_KEY_RE'));
      });
    }

    test('hosting/bodock/web-modules/meal/index.html checks resp.ok before parsing NEIS JSON', () {
      final html = File('${repoRoot.path}/hosting/bodock/web-modules/meal/index.html')
          .readAsStringSync();

      expect(html, contains('if (!resp.ok) {'));
      expect(html, contains('NEIS 급식 조회에 실패했습니다 (HTTP '));
    });
  });
}
