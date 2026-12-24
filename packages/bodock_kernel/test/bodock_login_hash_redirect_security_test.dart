import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('bodock-login OAuth hash fragment & redirect origin hardening', () {
    late Directory repoRoot;

    setUpAll(() {
      repoRoot = Directory.current.path.endsWith('bodock_kernel')
          ? Directory.current.parent.parent
          : Directory.current;
    });

    test('hosting/bodock-login/index.html uses hash fragment for web redirect tokens and rejects http:// for remote hosts', () {
      final html = File('${repoRoot.path}/hosting/bodock-login/index.html')
          .readAsStringSync();

      // Same-window redirect must put tokens in hashParams / dest.hash, not dest.searchParams.
      expect(html, contains('const hashParams = new URLSearchParams();'));
      expect(html, contains("hashParams.set('accessToken', payload.token);"));
      expect(html, contains("hashParams.set('token', payload.token);"));
      expect(html, contains('dest.hash = hashParams.toString();'));
      expect(html.contains("dest.searchParams.set('accessToken'"), isFalse);
      expect(html.contains("dest.searchParams.set('token'"), isFalse);
      expect(html.contains("dest.searchParams.set('idToken'"), isFalse);

      // Remote hosts must require https:; http: is restricted to localhost / 127.0.0.1.
      expect(html, contains("const isLocal = h === 'localhost' || h === '127.0.0.1';"));
      expect(html, contains('return isLocal ? parsed.origin : null;'));
      expect(html, contains("if (parsed.protocol !== 'https:') return null;"));

      // btnBack must reuse isAllowedRedirectOrigin instead of duplicating weaker check.
      expect(html, contains('if (isAllowedRedirectOrigin(redirect))'));

      // postMessage must not use wildcard targetOrigin.
      expect(html.contains(", '*'"), isFalse);
      expect(html.contains(', "*"'), isFalse);
    });

    test('hosting/bdo/index.html consumes hash fragment tokens and passes module launch token via hash', () {
      final html = File('${repoRoot.path}/hosting/bdo/index.html')
          .readAsStringSync();

      expect(html, contains("new URLSearchParams((location.hash || '').replace(/^#/, ''))"));
      expect(html, contains("history.replaceState({}, '', location.pathname);"));
      expect(html, contains('url.hash = frag.toString();'));
      expect(html.contains("url.searchParams.set('token', session.token)"), isFalse);
    });

    test('hosting/bdm/index.html consumes hash fragment tokens and strips token/idToken via replaceState', () {
      final html = File('${repoRoot.path}/hosting/bdm/index.html')
          .readAsStringSync();

      expect(html, contains("new URLSearchParams((location.hash || '').replace(/^#/, ''))"));
      expect(html, contains('} else if (token || idToken || classCode) {'));
      expect(html, contains('history.replaceState({}, \'\', `${location.pathname}${qs}`);'));
    });

    test('bodock_web_platform_web.dart prioritizes hash fragment params over query params', () {
      final dart = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/runtime/bodock_web_platform_web.dart',
      ).readAsStringSync();

      expect(dart, contains('...queryParams,\n      ...hashParams,'));
    });
  });
}
