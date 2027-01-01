import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/evc/bodock_local_html_host_io.dart';
import 'package:flutter_test/flutter_test.dart';

String _repoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/database.rules.json').existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  return Directory.current.path;
}

void main() {
  group('Round 29 Wave 2 deep audit regressions', () {
    test('BodockDomains.isTrustedLoginOrigin rejects wildcard subdomains and userinfo', () {
      expect(BodockDomains.isTrustedLoginOrigin('https://login.bodock.753210.xyz'), isTrue);
      expect(BodockDomains.isTrustedLoginOrigin('https://bodock-login.web.app'), isTrue);
      expect(BodockDomains.isTrustedLoginOrigin('http://localhost:8080'), isTrue);
      expect(BodockDomains.isTrustedLoginOrigin('https://evil.753210.xyz'), isFalse);
      expect(BodockDomains.isTrustedLoginOrigin('https://user:pass@login.bodock.753210.xyz'), isFalse);
    });

    test('BodockKernelUpdateService.isAllowedUpdateUri enforces initial vs redirect host allowlist', () {
      expect(
        BodockKernelUpdateService.isAllowedUpdateUri(
          Uri.parse('https://github.com/hiJiwho/Bodock-releases/releases/download/v1/app.zip'),
        ),
        isTrue,
      );
      expect(
        BodockKernelUpdateService.isAllowedUpdateUri(
          Uri.parse('https://objects.githubusercontent.com/some/asset.zip'),
          isRedirect: false,
        ),
        isFalse,
      );
      expect(
        BodockKernelUpdateService.isAllowedUpdateUri(
          Uri.parse('https://objects.githubusercontent.com/some/asset.zip'),
          isRedirect: true,
        ),
        isTrue,
      );
      expect(
        BodockKernelUpdateService.isAllowedUpdateUri(
          Uri.parse('https://evil.example.com/app.zip'),
          isRedirect: true,
        ),
        isFalse,
      );
      expect(
        BodockKernelUpdateService.isAllowedUpdateUri(
          Uri.parse('http://github.com/hiJiwho/Bodock-releases/releases/download/v1/app.zip'),
        ),
        isFalse,
      );
    });

    test('BodockUrlPolicy rejects embedded credentials while allowing localhost', () {
      expect(BodockUrlPolicy.isAllowedUrl('http://localhost:8080/test'), isTrue);
      expect(BodockUrlPolicy.isAllowedUrl('https://user:secret@example.com/a'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('https://example.com/a'), isTrue);
    });

    test('BodockErrorSanitizer masks cookie, x-auth-token, Token, private_key, code_verifier', () {
      const sample =
          'Cookie: sid=abc123; x-auth-token: tok_xyz; Authorization: Token secret999; '
          'url?private_key=pk123&code_verifier=cv456&code=503';
      final sanitized = BodockErrorSanitizer.sanitize(sample);
      expect(sanitized, isNot(contains('abc123')));
      expect(sanitized, isNot(contains('tok_xyz')));
      expect(sanitized, isNot(contains('secret999')));
      expect(sanitized, isNot(contains('pk123')));
      expect(sanitized, isNot(contains('cv456')));
      expect(sanitized, contains('code=503'));
    });

    test('BodockSubWindowArgs strips control chars and blocks non-http(s) URLs', () {
      const args = BodockSubWindowArgs(
        moduleId: 'sys-browser\n--evil=1',
        title: 'Title\r\nInjected',
        url: 'javascript:alert(1)',
      );
      final cli = args.toCliArgs();
      expect(cli.any((a) => a.contains('\n') || a.contains('\r')), isFalse);
      expect(cli.any((a) => a.startsWith('--url=')), isFalse);
    });

    test('BodockStandaloneHostApi blocks unsafe schemes and non-pdf annotation paths', () async {
      var opened = false;
      final api = BodockStandaloneHostApi(
        config: BodockStandaloneHostConfig(
          useInMemoryStorage: true,
          onOpenExternalUrl: (_) async {
            opened = true;
            return true;
          },
        ),
      );
      expect(await api.openExternalUrl('file:///etc/passwd'), isFalse);
      expect(await api.openExternalUrl('javascript:alert(1)'), isFalse);
      expect(opened, isFalse);
      expect(await api.openExternalUrl('https://bodock.753210.xyz'), isTrue);
      expect(opened, isTrue);

      final badSave = await api.pdf.saveAnnotations('/tmp/not_a_pdf.txt', {'1': []});
      expect(badSave['ok'], isFalse);
      final badLoad = await api.pdf.loadAnnotations('/tmp/evil\x00.pdf');
      expect(badLoad['ok'], isFalse);
    });

    test('BodockLocalHtmlHost rejects DNS-rebinding Host and cross-origin Origin headers', () async {
      final host = createPlatformLocalHtmlHost();
      final handle = await host.hostViaLoopbackHttp('<html><body>ok</body></html>');
      try {
        final uri = Uri.parse(handle.url);
        final client = HttpClient();
        try {
          final badHostReq = await client.getUrl(uri);
          badHostReq.headers.set(HttpHeaders.hostHeader, 'attacker.example:80');
          final badHostResp = await badHostReq.close();
          expect(badHostResp.statusCode, HttpStatus.forbidden);
          await badHostResp.drain<void>();

          final badOriginReq = await client.getUrl(uri);
          badOriginReq.headers.set('origin', 'https://attacker.example');
          final badOriginResp = await badOriginReq.close();
          expect(badOriginResp.statusCode, HttpStatus.forbidden);
          await badOriginResp.drain<void>();

          final okReq = await client.getUrl(uri);
          final okResp = await okReq.close();
          expect(okResp.statusCode, HttpStatus.ok);
          await okResp.drain<void>();
        } finally {
          client.close(force: true);
        }
      } finally {
        await handle.dispose();
      }
    });

    test('RTDB, Firestore, workflow, and PowerShell hardening static contracts hold', () {
      final root = _repoRoot();
      final dbRules = jsonDecode(
        File('$root/database.rules.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final rules = dbRules['rules'] as Map<String, dynamic>;
      final passkey = rules['passkey'] as Map<String, dynamic>;
      final sessionWrite =
          ((passkey['sessions'] as Map)['\$session_id'] as Map)['.write'] as String;
      expect(sessionWrite, contains("!data.hasChild('ownerUid') && !newData.hasChild('ownerUid')"));
      expect(sessionWrite, contains("!auth.token.email.toLowerCase().endsWith('.bodock.local')"));

      final firestore = File('$root/firestore.rules').readAsStringSync();
      expect(firestore, contains("request.auth.token.get('email_verified', false) == true"));
      expect(firestore, contains('request.resource.data.keys().size() <= 16'));

      final ciWebYml =
          File('$root/.github/workflows/ci-bodock-web.yml').readAsStringSync();
      final ciWebActive = ciWebYml
          .split(RegExp(r'\r?\n'))
          .where((l) => !RegExp(r'^\s*#').hasMatch(l))
          .join('\n');
      expect(ciWebActive, contains('persist-credentials: false'));
      expect(ciWebActive, isNot(contains('FIREBASE_SERVICE_ACCOUNT')));

      final docTools = File(
        '$root/packages/bodock_kernel/lib/src/services/document_tools_service.dart',
      ).readAsStringSync();
      expect(docTools, contains('FromBase64String'));
    });
  });
}
