import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/hosting/bodock-login/sso.html').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate Bodock repo root from ${Directory.current.path}');
}

void main() {
  final root = _findRepoRoot();
  final ssoHtml = File('${root.path}/hosting/bodock-login/sso.html').readAsStringSync();

  group('hosting/bodock-login/sso.html origin & source guard (BDK-R4-05)', () {
    test('uses explicit ALLOWED_ORIGINS allowlist without localhost or 753210.xyz wildcards', () {
      expect(ssoHtml, contains('var ALLOWED_ORIGINS = new Set(['));
      expect(ssoHtml, contains('return ALLOWED_ORIGINS.has(origin.toLowerCase());'));
      expect(ssoHtml, isNot(contains('LOCAL_ORIGIN_RE')));
      expect(ssoHtml, isNot(contains(r'([a-z0-9-]+\.)*753210\.xyz')));
      expect(ssoHtml, isNot(contains('localhost')));
      expect(ssoHtml, isNot(contains('127.0.0.1')));
    });

    test('includes owned .web.app origins used by sso-client.js consumers', () {
      for (final origin in const [
        'https://bdm.web.app',
        'https://bodock-admin.web.app',
        'https://bdo.web.app',
        'https://bodock-by-jiwho.web.app',
      ]) {
        expect(ssoHtml, contains("'$origin'"));
      }
    });

    test('validates event.source matches window.parent before handling postMessage', () {
      expect(
        ssoHtml,
        contains('if (!event.source || event.source === window || event.source !== window.parent) return;'),
      );
    });
  });
}
