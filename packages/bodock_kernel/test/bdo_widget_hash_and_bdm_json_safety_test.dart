import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('bdo widget iframe hash token & bdm timetable JSON.parse safety', () {
    late Directory repoRoot;

    setUpAll(() {
      repoRoot = Directory.current.path.endsWith('bodock_kernel')
          ? Directory.current.parent.parent
          : Directory.current;
    });

    test('hosting/bdo/index.html passes widget iframe token in hash fragment instead of query string', () {
      final html =
          File('${repoRoot.path}/hosting/bdo/index.html').readAsStringSync();

      expect(html, contains('const wFrag = new URLSearchParams();'));
      expect(html, contains("wFrag.set('token', session.token);"));
      expect(html, contains('wUrl.hash = wFrag.toString();'));
      expect(html.contains("wUrl.searchParams.set('token', session.token)"), isFalse);
      expect(html.contains("url.searchParams.set('token', session.token)"), isFalse);
    });

    test('hosting/bdm/index.html guards timetable localStorage JSON.parse against corrupted data', () {
      final html =
          File('${repoRoot.path}/hosting/bdm/index.html').readAsStringSync();

      expect(html, contains('const parsedSaved = JSON.parse(localStorage.getItem(lsKey)'));
      expect(html, contains("typeof parsedSaved === 'object' && !Array.isArray(parsedSaved)"));
      expect(
        html.contains("let saved = JSON.parse(localStorage.getItem(lsKey) || '{}');"),
        isFalse,
      );
    });

    test('functions/src/cloud_auth.js validates redirect_uri origin against isAllowedOrigin', () {
      final src = File('${repoRoot.path}/functions/src/cloud_auth.js')
          .readAsStringSync();

      expect(src, contains('const parsedRedirect = new URL(redirect_uri);'));
      expect(src, contains('redirectOrigin = parsedRedirect.origin;'));
      expect(src, contains('if (!isAllowedOrigin(redirectOrigin, env))'));
    });
  });
}
