import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var depth = 0; depth < 6; depth++) {
    if (File('${dir.path}/firebase.json').existsSync() &&
        Directory('${dir.path}/hosting').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  fail('Could not locate repository root containing firebase.json and hosting/');
}

void main() {
  final root = _findRepoRoot();

  group('Track AI-1: Cross-Subdomain SSO invariants', () {
    test('bodock-login persists SSO on auth, clears on logout, and gates redirect origin', () {
      final html = File('${root.path}/hosting/bodock-login/index.html').readAsStringSync();
      expect(
        RegExp(r'persistCrossSubdomainSso\s*\(\s*\{').hasMatch(html),
        isTrue,
        reason: 'finalizeAuthResult must invoke persistCrossSubdomainSso()',
      );
      expect(
        html,
        contains("q.get('action') !== 'logout'"),
      );
      expect(
        html,
        contains('clearCrossSubdomainSso();'),
      );
      expect(
        html,
        contains('firebase.auth().signOut()'),
      );
      expect(
        html,
        contains("isAllowedRedirectOrigin(activeRedirect) ? activeRedirect : 'https://fast.bodock.753210.xyz'"),
      );
    });

    test('sso.html scopes postMessage targetOrigin and sso-client.js uses /sso without poisoning promise', () {
      final ssoHtml = File('${root.path}/hosting/bodock-login/sso.html').readAsStringSync();
      expect(ssoHtml, isNot(contains("postMessage({ type: 'BODOCK_SSO_LOGOUT' }, '*')")));
      expect(ssoHtml, contains('resolveParentOrigin()'));

      final ssoClient = File('${root.path}/hosting/bodock-login/sso-client.js').readAsStringSync();
      expect(ssoClient, contains("SSO_ORIGIN + '/sso'"));
      expect(ssoClient, isNot(contains("SSO_ORIGIN + '/sso.html'")));
      expect(ssoClient, contains('iframePromise = null;'));
    });

    test('firebase.json unblocks /sso iframe while keeping X-Frame-Options DENY on login root', () {
      final cfg = jsonDecode(File('${root.path}/firebase.json').readAsStringSync())
          as Map<String, dynamic>;
      final hosting = (cfg['hosting'] as List).cast<Map<String, dynamic>>();
      final loginTarget = hosting.firstWhere((e) => e['target'] == 'bodock-login');
      final headers = (loginTarget['headers'] as List).cast<Map<String, dynamic>>();

      final wildcardRule = headers.firstWhere((r) => r['source'] == '**');
      final wildcardKeys = (wildcardRule['headers'] as List)
          .cast<Map<String, dynamic>>()
          .map((h) => h['key'])
          .toList();
      expect(wildcardKeys, isNot(contains('X-Frame-Options')));

      final rootRule = headers.firstWhere((r) => r['source'] == '/');
      final rootHeaders = (rootRule['headers'] as List).cast<Map<String, dynamic>>();
      expect(
        rootHeaders.any((h) => h['key'] == 'X-Frame-Options' && h['value'] == 'DENY'),
        isTrue,
      );

      final ssoRule = headers.firstWhere((r) => r['source'] == '/sso');
      final ssoHeaders = (ssoRule['headers'] as List).cast<Map<String, dynamic>>();
      expect(
        ssoHeaders.any(
          (h) =>
              h['key'] == 'Content-Security-Policy' &&
              (h['value'] as String).contains('frame-ancestors') &&
              (h['value'] as String).contains('https://*.753210.xyz'),
        ),
        isTrue,
      );
    });
  });

  group('Track AI-1: Installer consent & split-launcher invariants', () {
    test('install.ps1 and install.sh enforce Origin consent on POST /install too', () {
      final ps1 = File('${root.path}/hosting/install/install.ps1').readAsStringSync();
      final ps1InstallIdx = ps1.indexOf(r"if ($method -eq 'POST' -and $path -eq '/install')");
      expect(ps1InstallIdx, isNot(-1));
      final ps1InstallSlice = ps1.substring(ps1InstallIdx, ps1InstallIdx + 900);
      expect(ps1InstallSlice, contains('Confirm-OriginConsent -Origin \$allowedOrigin'));
      expect(ps1, contains('bodock-install\\.web\\.app'));

      final sh = File('${root.path}/hosting/install/install.sh').readAsStringSync();
      final shInstallIdx = sh.indexOf('def do_POST(self)');
      expect(shInstallIdx, isNot(-1));
      final shInstallSlice = sh.substring(shInstallIdx, shInstallIdx + 900);
      expect(shInstallSlice, contains('confirm_origin_consent(allowed_origin)'));
      expect(sh, contains('bodock-install\\.web\\.app'));
    });

    test('installer app.js handles 403 origin_denied and resolves split Windows launcher URLs', () {
      final appJs = File('${root.path}/hosting/install/app.js').readAsStringSync();
      expect(appJs, contains('STATES.BRIDGE_DENIED'));
      expect(appJs, contains("errData.error === 'origin_denied'"));
      expect(appJs, contains('windowsCodockLauncherUrl'));
      expect(appJs, contains('BoDock-Install.exe'));

      final mainForm = File('${root.path}/tools/windows_installer/MainForm.cs').readAsStringSync();
      expect(mainForm, contains('!string.Equals(descriptor.Id, LockedAppId'));

      final headers = File('${root.path}/hosting/install/_headers').readAsStringSync();
      expect(headers, contains('/app.js'));
      expect(headers, contains('/styles.css'));
      expect(headers, contains('Referrer-Policy: strict-origin-when-cross-origin'));
    });
  });

  group('Track AI-2: Workers deletion & Functions 404 fallbacks', () {
    test('hosting/bdm/index.html removes dead comcigan.753210.xyz copy and checks content-type', () {
      final bdmHtml = File('${root.path}/hosting/bdm/index.html').readAsStringSync();
      expect(bdmHtml, isNot(contains('comcigan.753210.xyz')));
      expect(bdmHtml, contains("ct.includes('application/json')"));
      expect(bdmHtml, contains('AbortController'));
    });

    test('drive_write_service classifies HTML 404 from undeployed /api/bdm-cloud as SERVICE_UNAVAILABLE', () {
      final htmlErr = BodockDriveWriteService.parseCloudError(
        404,
        '<!DOCTYPE html><html><head><title>Page Not Found</title></head><body>404</body></html>',
        headers: const {'content-type': 'text/html; charset=utf-8'},
      );
      expect(htmlErr.code, 'SERVICE_UNAVAILABLE');
      expect(htmlErr.message, contains('클라우드 저장소 API'));

      final jsonErr = BodockDriveWriteService.parseCloudError(
        404,
        '{"error":{"message":"File not found"}}',
        headers: const {'content-type': 'application/json'},
      );
      expect(jsonErr.code, 'NOT_FOUND');
    });

    test('cloud_auth.js accepts both refresh_token and refreshToken', () {
      final cloudAuth = File('${root.path}/functions/src/cloud_auth.js').readAsStringSync();
      expect(cloudAuth, contains('nonEmptyString(body.refresh_token) || nonEmptyString(body.refreshToken)'));
    });

    test('firebase.json preserves bodock 0-redirects and fixes clouddock .well-known header order', () {
      final cfg = jsonDecode(File('${root.path}/firebase.json').readAsStringSync())
          as Map<String, dynamic>;
      final hosting = (cfg['hosting'] as List).cast<Map<String, dynamic>>();

      final bodockTarget = hosting.firstWhere((e) => e['target'] == 'bodock');
      expect(bodockTarget['redirects'], isNull);

      final clouddockTarget = hosting.firstWhere((e) => e['target'] == 'clouddock');
      final cdHeaders = (clouddockTarget['headers'] as List).cast<Map<String, dynamic>>();
      final wkIdx = cdHeaders.indexWhere((r) => r['source'] == '/.well-known/{webauthn,assetlinks.json}');
      final lastWildcardIdx = cdHeaders.lastIndexWhere((r) => r['source'] == '**');
      expect(wkIdx, greaterThan(lastWildcardIdx));

      // Verify migrated hosting/clouddock/_headers rules live in firebase.json
      for (final bdmSource in const ['/*.BDM', '/**/*.BDM']) {
        final rule = cdHeaders.firstWhere((r) => r['source'] == bdmSource);
        final kv = (rule['headers'] as List).cast<Map<String, dynamic>>();
        expect(
          kv.any((h) => h['key'] == 'Content-Type' && h['value'] == 'application/octet-stream'),
          isTrue,
          reason: 'clouddock $bdmSource must set Content-Type: application/octet-stream',
        );
        expect(
          kv.any((h) => h['key'] == 'X-Content-Type-Options' && h['value'] == 'nosniff'),
          isTrue,
          reason: 'clouddock $bdmSource must set X-Content-Type-Options: nosniff',
        );
      }
      expect(File('${root.path}/hosting/clouddock/_headers').existsSync(), isFalse);

      // Verify webauthn includes both *.web.app and verified *.753210.xyz origins
      final webauthn = jsonDecode(
        File('${root.path}/hosting/clouddock/.well-known/webauthn').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(
        webauthn['origins'],
        containsAll(const [
          'https://clouddock.web.app',
          'https://bodock.web.app',
          'https://bodock-teacher.web.app',
          'https://bdo.web.app',
          'https://clouddock.753210.xyz',
          'https://bodock.753210.xyz',
          'https://teach.753210.xyz',
          'https://bdo.753210.xyz',
        ]),
      );

      final teacherTarget = hosting.firstWhere((e) => e['target'] == 'bodock-teacher');
      final mainJsRule = (teacherTarget['headers'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((r) => r['source'] == '/main.dart.js');
      expect(
        (mainJsRule['headers'] as List).cast<Map<String, dynamic>>().any(
          (h) => h['key'] == 'Cache-Control' && h['value'] == 'public, max-age=0, must-revalidate',
        ),
        isTrue,
      );
    });

    test('cd-bodock-hosting.yml and retired deploy-web.yml are fail-closed with zero live deploys in draft', () {
      final cdYml = File('${root.path}/.github/workflows/cd-bodock-hosting.yml').readAsStringSync();
      final legacyYml = File('${root.path}/.github/workflows/deploy-web.yml').readAsStringSync();
      expect(cdYml, contains('::error title=CD Fail-Closed Draft::'));
      expect(legacyYml, contains('::error title=Retired Workflow::'));
    });

    test('bdo sysmod registry.json remains consistent with requiredSystemModuleIds', () {
      final reg = jsonDecode(
        File('${root.path}/hosting/bdo/sysmod/registry.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final ids = (reg['modules'] as List)
          .cast<Map<String, dynamic>>()
          .map((m) => m['id'] as String)
          .toSet();
      expect(
        {...ids, 'timetable'},
        containsAll(BodockModuleManager.requiredSystemModuleIds),
      );
    });
  });
}
