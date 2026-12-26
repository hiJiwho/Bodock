@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/evc/bodock_local_html_host_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Minimal Dart string/comment stripper matching R45 lexer rules so embedded
/// PowerShell/JS `catch {}` literals never trigger false positives.
String _stripDartStrings(String source) {
  final out = StringBuffer();
  final n = source.length;
  var i = 0;
  while (i < n) {
    final c = source.codeUnitAt(i);
    var isRaw = false;
    var quoteStart = i;
    if (c == 0x72 &&
        i + 1 < n &&
        (source.codeUnitAt(i + 1) == 0x27 ||
            source.codeUnitAt(i + 1) == 0x22)) {
      isRaw = true;
      quoteStart = i + 1;
    }
    final q = source.codeUnitAt(quoteStart);
    if (q == 0x27 || q == 0x22) {
      final isTriple = quoteStart + 2 < n &&
          source.codeUnitAt(quoteStart + 1) == q &&
          source.codeUnitAt(quoteStart + 2) == q;
      i = quoteStart + (isTriple ? 3 : 1);
      out.write(' ');
      while (i < n) {
        final cur = source.codeUnitAt(i);
        if (!isRaw && cur == 0x5C && i + 1 < n) {
          i += 2;
          continue;
        }
        if (isTriple) {
          if (i + 2 < n &&
              cur == q &&
              source.codeUnitAt(i + 1) == q &&
              source.codeUnitAt(i + 2) == q) {
            i += 3;
            break;
          }
        } else if (cur == q) {
          i += 1;
          break;
        }
        if (cur == 0x0A) out.write('\n');
        i++;
      }
      continue;
    }
    out.writeCharCode(c);
    i++;
  }
  return out.toString();
}

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/apps/bodock_class/lib').existsSync() &&
        Directory('${dir.path}/packages/bodock_kernel/lib').existsSync() &&
        Directory('${dir.path}/packages/bodock_module_sdk/lib').existsSync() &&
        Directory('${dir.path}/apps/bodock_standalone/lib').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate Bodock repo root from ${Directory.current.path}');
}

class _RecordingTransport implements BodockNativeWebViewTransport {
  final List<String> loadedUrls = <String>[];

  @override
  Future<void> loadUrl(String url) async {
    loadedUrls.add(url);
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {}
}

void main() {
  group('BDK-R46-01 (P1 B1): 4-root empty Dart catch hygiene guard', () {
    test('zero empty Dart catch blocks across all 4 lib roots', () {
      final repoRoot = _findRepoRoot();
      final emptyCatchRe = RegExp(r'\bcatch\s*(\([^)]*\))?\s*\{\s*\}');

      for (final relRoot in const [
        'apps/bodock_class/lib',
        'packages/bodock_kernel/lib',
        'packages/bodock_module_sdk/lib',
        'apps/bodock_standalone/lib',
      ]) {
        final dir = Directory('${repoRoot.path}/$relRoot');
        expect(dir.existsSync(), isTrue, reason: 'Missing $relRoot');
        final offenders = <String>[];
        for (final file in dir.listSync(recursive: true).whereType<File>()) {
          if (!file.path.endsWith('.dart')) continue;
          final stripped = _stripDartStrings(file.readAsStringSync());
          final m = emptyCatchRe.firstMatch(stripped);
          if (m != null) {
            final rel = file.path.replaceFirst('${repoRoot.path}/', '');
            offenders.add('$rel: ${m.group(0)}');
          }
        }
        expect(
          offenders,
          isEmpty,
          reason: 'Found empty Dart catch blocks in $relRoot: $offenders',
        );
      }
    });
  });

  group('BDK-R46-02 (P1 B2): Loopback callback path nonce & Sec-Fetch enforcement', () {
    test('startLoopbackCallbackServer & os.loopbackStart enforce /callback/<nonce>, Origin, Host, Sec-Fetch, and favicon 204', () async {
      final bridge = BodockRootBridge();
      final receivedEvents = <Map<String, dynamic>>[];
      bridge.onEvent('r46.loopback', (payloadJson) {
        final decoded = jsonDecode(payloadJson);
        if (decoded is Map<String, dynamic>) {
          receivedEvents.add(decoded);
        }
      });

      final startResJson = await bridge.invokeBridge(
        'os.loopbackStart',
        jsonEncode({'port': 0, 'eventName': 'r46.loopback'}),
        callerTier: BodockTier.system,
        callerModuleId: 'r46-test',
      );
      final startRes = jsonDecode(startResJson) as Map<String, dynamic>;
      expect(startRes['ok'], isTrue);
      final port = startRes['port'] as int;
      final nonce = startRes['nonce'] as String;
      final callbackUrl = startRes['callbackUrl'] as String;
      expect(port, greaterThan(0));
      expect(RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce), isTrue);
      expect(callbackUrl, equals('http://127.0.0.1:$port/callback/$nonce'));

      final client = HttpClient();
      try {
        // 1. Missing nonce -> 403 + 0 callbacks
        final rMissing = await client.getUrl(Uri.parse('http://127.0.0.1:$port/callback/'));
        final resMissing = await rMissing.close();
        await resMissing.drain<void>();
        expect(resMissing.statusCode, HttpStatus.forbidden);

        // 2. Typo/wrong nonce -> 403 + 0 callbacks
        final wrongNonce = '${nonce.substring(0, 31)}${nonce.endsWith('0') ? '1' : '0'}';
        final rWrong = await client.getUrl(Uri.parse('http://127.0.0.1:$port/callback/$wrongNonce'));
        final resWrong = await rWrong.close();
        await resWrong.drain<void>();
        expect(resWrong.statusCode, HttpStatus.forbidden);

        // 3. Arbitrary path -> 403 + 0 callbacks
        final rArb = await client.getUrl(Uri.parse('http://127.0.0.1:$port/x?code=ATTACKER'));
        final resArb = await rArb.close();
        await resArb.drain<void>();
        expect(resArb.statusCode, HttpStatus.forbidden);

        // 4. Origin: null -> 403 + 0 callbacks
        final rNullOrigin = await client.getUrl(Uri.parse('$callbackUrl?code=nullorigin'));
        rNullOrigin.headers.set('Origin', 'null');
        final resNullOrigin = await rNullOrigin.close();
        await resNullOrigin.drain<void>();
        expect(resNullOrigin.statusCode, HttpStatus.forbidden);

        // 5. Sec-Fetch-Site: cross-site -> 403 + 0 callbacks
        final rCrossSite = await client.getUrl(Uri.parse('$callbackUrl?code=cross'));
        rCrossSite.headers.set('Sec-Fetch-Site', 'cross-site');
        final resCrossSite = await rCrossSite.close();
        await resCrossSite.drain<void>();
        expect(resCrossSite.statusCode, HttpStatus.forbidden);

        // 6. Sec-Fetch-Mode: navigate + non-same-origin Sec-Fetch-Site -> 403
        final rNavSameSite = await client.getUrl(Uri.parse('$callbackUrl?code=nav'));
        rNavSameSite.headers.set('Sec-Fetch-Mode', 'navigate');
        rNavSameSite.headers.set('Sec-Fetch-Site', 'same-site');
        final resNavSameSite = await rNavSameSite.close();
        await resNavSameSite.drain<void>();
        expect(resNavSameSite.statusCode, HttpStatus.forbidden);

        // 7. Spoofed Host header -> 403 + 0 callbacks
        final rBadHost = await client.getUrl(Uri.parse('$callbackUrl?code=host'));
        rBadHost.headers.set(HttpHeaders.hostHeader, 'attacker.example:$port');
        final resBadHost = await rBadHost.close();
        await resBadHost.drain<void>();
        expect(resBadHost.statusCode, HttpStatus.forbidden);

        // 8. /favicon.ico -> 204 + 0 callbacks
        final rFav = await client.getUrl(Uri.parse('http://127.0.0.1:$port/favicon.ico'));
        final resFav = await rFav.close();
        await resFav.drain<void>();
        expect(resFav.statusCode, HttpStatus.noContent);

        expect(receivedEvents, isEmpty);

        // 9. Valid nonce -> 200 + exactly 1 callback
        final rOk = await client.getUrl(Uri.parse('$callbackUrl?code=legit123'));
        final resOk = await rOk.close();
        await resOk.drain<void>();
        expect(resOk.statusCode, HttpStatus.ok);
        expect(receivedEvents.length, 1);
        final query = receivedEvents.single['query'] as Map<String, dynamic>;
        expect(query['code'], 'legit123');
      } finally {
        client.close(force: true);
        await bridge.stopLoopbackCallbackServer(port);
        await bridge.dispose();
      }
    });
  });

  group('BDK-R46-04 (P2 B4): Local HTML host session token & IPv4-only Host check', () {
    test('requires ?t=<nonce> token, rejects [::1] Host, and passes WebView allowlist', () async {
      final host = createPlatformLocalHtmlHost();
      final handle = await host.hostViaLoopbackHttp('<html><body>R46</body></html>');
      final uri = Uri.parse(handle.url);
      final token = uri.queryParameters['t'] ?? '';
      expect(RegExp(r'^[a-f0-9]{32}$').hasMatch(token), isTrue);

      // Compatible with R45 WebView navigation allowlist
      expect(
        isAllowedNavigationUrl(handle.url, loopbackOrigin: uri),
        isTrue,
      );

      final client = HttpClient();
      try {
        // Missing token -> 403
        final noTokReq = await client.getUrl(uri.replace(queryParameters: {}));
        final noTokRes = await noTokReq.close();
        await noTokRes.drain<void>();
        expect(noTokRes.statusCode, HttpStatus.forbidden);

        // Wrong token -> 403
        final badTokReq = await client.getUrl(uri.replace(queryParameters: {'t': '0' * 32}));
        final badTokRes = await badTokReq.close();
        await badTokRes.drain<void>();
        expect(badTokRes.statusCode, HttpStatus.forbidden);

        // IPv6 [::1] Host rejected on IPv4-only bind -> 403
        final v6Req = await client.getUrl(uri);
        v6Req.headers.set(HttpHeaders.hostHeader, '[::1]:${uri.port}');
        final v6Res = await v6Req.close();
        await v6Res.drain<void>();
        expect(v6Res.statusCode, HttpStatus.forbidden);

        // Valid token -> 200
        final okReq = await client.getUrl(uri);
        final okRes = await okReq.close();
        final body = await utf8.decoder.bind(okRes).join();
        expect(okRes.statusCode, HttpStatus.ok);
        expect(body, '<html><body>R46</body></html>');
      } finally {
        client.close(force: true);
        await handle.dispose();
      }
    });
  });

  group('BDK-R46-08 & 09 (P2 B7/B8): Services & WebView follow-up hardening', () {
    test('BodockTextbookLookupService.buildGeneratedCoverDataUri XML-escapes untrusted text', () {
      const entry = BodockTextbookCatalogEntry(
        id: 'x',
        schoolLevel: '초등<script>',
        publisher: 'A&B"Pub',
        subject: "수학'1",
        title: '<b>제목</b>',
        accentColorArgb: 0xFF123456,
      );
      final dataUri = BodockTextbookLookupService.buildGeneratedCoverDataUri(entry);
      final b64 = dataUri.split(',').last;
      final svg = utf8.decode(base64Decode(b64));
      expect(svg, isNot(contains('<script>')));
      expect(svg, contains('&lt;script&gt;'));
      expect(svg, contains('A&amp;B&quot;Pub'));
      expect(svg, contains('&#39;'));
    });

    test('BodockDriveWriteService.deleteWithCascade aborts when 32-hex pointer fetch fails', () async {
      var deleteCalls = 0;
      final client = MockClient((req) async {
        if (req.method == 'GET' && req.url.queryParameters['alt'] == 'media') {
          return http.Response('Internal Server Error', 500);
        }
        if (req.method == 'DELETE') {
          deleteCalls++;
          return http.Response('', 204);
        }
        return http.Response('{}', 200);
      });
      final svc = BodockDriveWriteService(httpClient: client);
      try {
        final res = await svc.deleteWithCascade(
          fileId: 'ptr_file_id',
          fileName: '0123456789abcdef0123456789abcdef.json',
          accessToken: 'tok',
        );
        expect(res.ok, isFalse);
        expect(res.is32HexPointer, isTrue);
        expect(deleteCalls, 0);
      } finally {
        svc.dispose();
      }
    });

    test('BodockClassSessionService.fetchSessionByCode rejects string-encoded expired expiresAt', () async {
      final nowMs = DateTime(2026, 12, 26, 12, 0).millisecondsSinceEpoch;
      final expiredMs = nowMs - 60000;
      final client = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'status': 'active',
            'expiresAt': '$expiredMs',
            'schoolCode': 'S1',
            'classKey': '3-1',
          }),
          200,
        );
      });
      final svc = BodockClassSessionService(
        client: client,
        clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
      );
      final snap = await svc.fetchSessionByCode('123456');
      expect(snap, isNull);
    });

    test('BodockNativeWebViewController.loadUrl blocks javascript:, FILE://, and unauthorized origins', () async {
      final transport = _RecordingTransport();
      final ctrl = BodockNativeWebViewController(customTransport: transport);
      ctrl.allowedNavigationOrigins = const {'https://trusted.example'};
      try {
        await ctrl.loadUrl('javascript:alert(1)');
        await ctrl.loadUrl('FILE:///etc/passwd');
        await ctrl.loadUrl('https://evil.example/phish');
        expect(transport.loadedUrls, isEmpty);
        expect(ctrl.lastError, isNotNull);

        await ctrl.loadUrl('https://trusted.example/app');
        expect(transport.loadedUrls, ['https://trusted.example/app']);

        final hostedFile = Uri.file('${Directory.systemTemp.path}/bodock_webview_file_x/index.html');
        final siblingFile = Uri.file('${Directory.systemTemp.path}/other.html');
        expect(
          isAllowedNavigationUrl(hostedFile.toString(), allowedHostedFileUri: hostedFile),
          isTrue,
        );
        expect(
          isAllowedNavigationUrl(siblingFile.toString(), allowedHostedFileUri: hostedFile),
          isFalse,
        );

        final bootstrap = buildBodockJsBridgeNonceBootstrapScript();
        expect(bootstrap, contains('window.BodockBridge'));
      } finally {
        await ctrl.disposePlatformWebView();
        ctrl.dispose();
      }
    });
  });

  group('BDK-R46-06 & 10: pumpAndSettle zero guard & functional identifiers guard', () {
    test('R46 new and migrated test files contain zero pumpAndSettle() calls', () {
      final repoRoot = _findRepoRoot();
      final migratedAndNew = const [
        'apps/bodock_standalone/test/standalone_ux_and_security_test.dart',
        'packages/bodock_kernel/test/bodock_tbp_batch3_test.dart',
        'packages/bodock_kernel/test/bodock_097_batch2_fixes_test.dart',
        'packages/bodock_kernel/test/bodock_pendock_batch4b_test.dart',
        'packages/bodock_kernel/test/bodock_tbp_viewer_v2_test.dart',
        'packages/bodock_kernel/test/clockdock_timer_custom_reset_test.dart',
        'packages/bodock_kernel/test/bodock_r46_deep_audit_test.dart',
        'apps/bodock_class/test/bodock_r46_class_audit_test.dart',
        'packages/bodock_module_sdk/test/bodock_module_sdk_test.dart',
      ];
      final re = RegExp(r'pumpAndSettle\(');
      for (final rel in migratedAndNew) {
        final file = File('${repoRoot.path}/$rel');
        expect(file.existsSync(), isTrue, reason: 'Missing $rel');
        final stripped = _stripDartStrings(file.readAsStringSync());
        expect(
          re.allMatches(stripped).length,
          0,
          reason: '$rel must not contain pumpAndSettle()',
        );
      }
    });

    test('functional installer and runner identifiers remain untouched', () {
      final repoRoot = _findRepoRoot();
      final runnerRc = File('${repoRoot.path}/apps/bodock_class/windows/runner/Runner.rc')
          .readAsStringSync();
      expect(runnerRc, contains('VALUE "ProductName", "Bo-dock"'));
      expect(runnerRc, contains('VALUE "OriginalFilename", "Bo-dock.exe"'));
      expect(runnerRc, contains('VALUE "FileDescription", "Bodock"'));

      final cs = File('${repoRoot.path}/tools/installer/BoDockInstaller.cs')
          .readAsStringSync();
      expect(cs, contains('"Bo-dock.exe"'));

      final swift = File('${repoRoot.path}/tools/installer_macos/BoDockMacInstaller.swift')
          .readAsStringSync();
      expect(swift, contains('/Applications/Bo-dock.app'));
    });
  });
}
