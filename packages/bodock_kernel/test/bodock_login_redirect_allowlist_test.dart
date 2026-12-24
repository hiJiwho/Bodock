import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/hosting/bodock-login/index.html').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();
  final loginHtml = File('${repoRoot.path}/hosting/bodock-login/index.html')
      .readAsStringSync();

  group('hosting/bodock-login redirect origin allowlist (BDK-R3-03)', () {
    test('does not use wildcard bodock-/codock-/boardest- regex for Firebase Hosting redirects', () {
      expect(
        loginHtml,
        isNot(contains(r'(bodock|codock|boardest)(-[a-z0-9-]+)*')),
      );
      expect(loginHtml, contains('const ALLOWED_FIREBASE_SITE_IDS = new Set(['));
      expect(loginHtml, contains('ALLOWED_FIREBASE_SITE_IDS.has(siteId)'));
    });

    test('includes explicit owned Firebase Hosting site IDs and keeps 753210.xyz + localhost checks', () {
      for (final siteId in const [
        "'bodock'",
        "'bodock-teacher'",
        "'bodock-admin'",
        "'bodock-login'",
        "'clouddock'",
        "'bdm'",
        "'bdo'",
        "'codock'",
        "'codock-by-jiwho'",
        "'bodock-class-753210'",
        "'bodock-login-753210'",
        "'bodock-login-os'",
        "'boardest-teacher-oauth'",
      ]) {
        expect(loginHtml, contains(siteId));
      }
      expect(loginHtml, contains("h === '753210.xyz' || h.endsWith('.753210.xyz')"));
    });
  });
}
