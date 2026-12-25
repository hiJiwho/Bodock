import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/database.rules.json').existsSync() &&
        File('${dir.path}/firebase.json').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final root = _findRepoRoot();

  group('BDK-R28-01: hosting/bodock-shell open redirect hardening', () {
    test('normalizes leading slashes and enforces allowedOrigin post-condition', () {
      final html = File('${root.path}/hosting/bodock-shell/index.html').readAsStringSync();
      expect(html, contains('Object.prototype.hasOwnProperty.call(ROUTES, host)'));
      expect(html, contains(r"replace(/^\/+/, '')"));
      expect(html, contains('if (url.origin !== allowedOrigin)'));
    });
  });

  group('BDK-R28-02: hosting/bdo/pdf-pen CVE-2024-4367 & page-cap hardening', () {
    test('disables PDF.js eval/XFA, enforces MAX_PDF_PAGES, and cancels superseded renders', () {
      final html = File('${root.path}/hosting/bdo/pdf-pen/index.html').readAsStringSync();
      expect(html, contains('isEvalSupported: false'));
      expect(html, contains('enableXfa: false'));
      expect(html, contains('const MAX_PDF_PAGES = 150;'));
      expect(html, contains('activeRenderTask.cancel()'));
    });
  });

  group('BDK-R28-03 & BDK-R28-04: Cloud Functions & test wiring hardening', () {
    test('bdm_cloud.js rejects dot-segment fileId and redacts internal error messages', () {
      final src = File('${root.path}/functions/src/bdm_cloud.js').readAsStringSync();
      expect(src, contains("fileId !== '.'"));
      expect(src, contains("fileId !== '..'"));
      expect(src, contains("reason: 'upstream_request_failed'"));
      expect(src, contains(r'\u202A-\u202E'));
    });

    test('comcigan.js enforces GET/HEAD/OPTIONS, clamps offset, and preserves data cache on session refresh', () {
      final src = File('${root.path}/functions/src/comcigan.js').readAsStringSync();
      expect(src, contains("request.method !== 'GET' && request.method !== 'HEAD'"));
      expect(src, contains('Math.max(-2, Math.min(12, rawOffset))'));
      expect(src, isNot(contains('clearComciSessionCache();\n      if (!fromCache || attempt > 0)')));
    });

    test('functions/package.json runs all test suites including comcigan_cache_rl and http_adapter', () {
      final pkg = jsonDecode(File('${root.path}/functions/package.json').readAsStringSync())
          as Map<String, dynamic>;
      final testScript = (pkg['scripts'] as Map<String, dynamic>)['test'].toString();
      expect(testScript, contains('test/comcigan_cache_rl.test.mjs'));
      expect(testScript, contains('test/http_adapter.test.mjs'));
      expect(testScript, contains('test/round28_deep_audit.test.mjs'));
    });
  });

  group('BDK-R28-05: firebase.json & hosting/bodock/_headers frame-ancestors hardening', () {
    test('no *.web.app wildcard in firebase.json or hosting/bodock/_headers', () {
      final fbRaw = File('${root.path}/firebase.json').readAsStringSync();
      expect(fbRaw, isNot(contains('https://*.web.app')));

      final headersRaw = File('${root.path}/hosting/bodock/_headers').readAsStringSync();
      expect(headersRaw, isNot(contains('https://*.web.app')));
    });

    test('bodock-login catch-all ** sets frame-ancestors none and no-store without X-Frame-Options', () {
      final fb = jsonDecode(File('${root.path}/firebase.json').readAsStringSync())
          as Map<String, dynamic>;
      final hosting = (fb['hosting'] as List).cast<Map<String, dynamic>>();
      final loginTarget = hosting.firstWhere((e) => e['target'] == 'bodock-login');
      final headers = (loginTarget['headers'] as List).cast<Map<String, dynamic>>();
      final wildcard = headers.firstWhere((h) => h['source'] == '**');
      final list = (wildcard['headers'] as List).cast<Map<String, dynamic>>();
      expect(list.any((h) => h['key'] == 'Content-Security-Policy' && h['value'] == "frame-ancestors 'none'"), isTrue);
      expect(list.any((h) => h['key'] == 'Cache-Control' && (h['value'] as String).contains('no-store')), isTrue);
      expect(list.any((h) => h['key'] == 'X-Frame-Options'), isFalse);
    });
  });

  group('BDK-R28-06: hosting/clouddock/connect/index.html OTP fallback & metadata clamp', () {
    test('handleOtpConnect derives OTP session key and onManualKeyInput resets expiresAtMs', () {
      final html = File('${root.path}/hosting/clouddock/connect/index.html').readAsStringSync();
      expect(html, contains('const otpSessionKey = await buildOtpSessionKey(code);'));
      expect(html, contains('expiresAtMs = null;'));
      expect(html, contains('String(schoolId || "").slice(0, 48)'));
      expect(html, contains('String(schoolName || "").slice(0, 80)'));
      expect(html, contains('String(deviceLabel || "").slice(0, 64)'));
    });
  });

  group('BDK-R28-07 & BDK-R28-08: Kernel installer, zipExtract, and netFetch hardening', () {
    test('remote module installer validates manifest.id and containment within modules root', () {
      final src = File(
        '${root.path}/packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
      ).readAsStringSync();
      expect(src, contains("Invalid module id in manifest:"));
      expect(src, contains("Module install path escapes modules root:"));
    });

    test('BodockRootBridge.zipExtract rejects traversal & NUL bytes while allowing benign double-dot filenames', () async {
      final bridge = BodockRootBridge();

      // Benign filename with double-dot inside segment should succeed
      final goodArchive = Archive()
        ..addFile(ArchiveFile('notes..v2.txt', 2, utf8.encode('ok')));
      final goodZip = Uint8List.fromList(ZipEncoder().encode(goodArchive));
      final extracted = await bridge.zipExtract(goodZip);
      expect(extracted.containsKey('notes..v2.txt'), isTrue);

      // Traversal segment should fail
      final badArchive = Archive()
        ..addFile(ArchiveFile('../escape.txt', 3, utf8.encode('bad')));
      final badZip = Uint8List.fromList(ZipEncoder().encode(badArchive));
      await expectLater(
        bridge.zipExtract(badZip),
        throwsA(isA<FormatException>()),
      );

      // NUL byte should fail
      final nulArchive = Archive()
        ..addFile(ArchiveFile('a\u0000b.txt', 3, utf8.encode('bad')));
      final nulZip = Uint8List.fromList(ZipEncoder().encode(nulArchive));
      await expectLater(
        bridge.zipExtract(nulZip),
        throwsA(isA<FormatException>()),
      );
    });

    test('BodockSyscalls.netFetch rejects non-http(s) schemes and empty host', () async {
      final syscalls = BodockSyscalls();
      for (final badUrl in const [
        'file:///etc/passwd',
        'javascript:alert(1)',
        'data:text/plain,hello',
        '/relative/path',
      ]) {
        await expectLater(
          syscalls.netFetch(badUrl),
          throwsA(isA<ArgumentError>()),
          reason: 'Expected ArgumentError for $badUrl',
        );
      }
      syscalls.dispose();
    });
  });

  group('BDK-R28-09 & BDK-R28-10: bdo, boteach, join, installer, and CLI hardening', () {
    test('hosting/bdo/index.html sandboxes widget iframes and scopes #token= to msg widget', () {
      final html = File('${root.path}/hosting/bdo/index.html').readAsStringSync();
      expect(html, contains("iframe.setAttribute('sandbox', 'allow-scripts allow-same-origin allow-forms allow-popups');"));
      expect(html, contains("session.role === 'teacher' && session.token && mod.id === 'msg'"));
      expect(html, contains('const targetSession = activeSession;'));
    });

    test('hosting/boteach/index.html masks plaintext OTP in activity logs and guards rm.tier', () {
      final f = File('${root.path}/hosting/boteach/index.html');
      if (!f.existsSync()) return;
      final html = f.readAsStringSync();
      expect(html, isNot(contains("addLog('6자리 Stegano OTP 발급: ' + currentOtp)")));
      expect(html, isNot(contains("addLog('OTP 클립보드 복사: ' + currentOtp)")));
      expect(html, contains("String(rm.tier || '').toLowerCase()"));
    });

    test('hosting/install/app.js resolves singleWinApp metadata object via getAppMeta', () {
      final js = File('${root.path}/hosting/install/app.js').readAsStringSync();
      expect(
        js,
        contains('const singleWinApp = selectedWinApps.length === 1 ? getAppMeta(state.manifest, selectedWinApps[0]) : null;'),
      );
    });

    test('tools/bodock_cli/bin/bodock.js validates manifest.id/version and uses realpath containment', () {
      final js = File('${root.path}/tools/bodock_cli/bin/bodock.js').readAsStringSync();
      expect(js, contains('Unsafe manifest.id:'));
      expect(js, contains('Unsafe manifest.version:'));
      expect(js, contains('fs.realpathSync(absDir)'));
      expect(js, contains('path.relative(realRoot, realTarget)'));
    });

    test('hosting/bodock/join/index.html stops polling on terminal 401/403/404 errors', () {
      final html = File('${root.path}/hosting/bodock/join/index.html').readAsStringSync();
      expect(html, contains('err.status === 401 || err.status === 403 || err.status === 404'));
    });
  });
}
