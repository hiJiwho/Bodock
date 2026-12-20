import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var depth = 0; depth < 6; depth++) {
    if (File('${dir.path}/docs/EXTERNAL_API.md').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate Bodock repository root from ${Directory.current.path}');
}

void main() {
  group('BDM Cloud Public API, docs/EXTERNAL_API.md & SDK CORS parity (9-3)', () {
    test('BodockDomains.bdmCloudApiBaseUrl is centralized and preserved by legacy canonicalizer', () {
      expect(BodockDomains.bdmCloudApiBaseUrl, 'https://cloud.bodock.753210.xyz');
      expect(
        BodockDomains.canonicalizeLegacyAliasUrl(
          '${BodockDomains.bdmCloudApiBaseUrl}/api/bdm-cloud/files',
        ),
        'https://cloud.bodock.753210.xyz/api/bdm-cloud/files',
      );
    });

    test('docs/EXTERNAL_API.md documents BDM Cloud endpoints, security boundary, errors, and CORS', () {
      final root = _findRepoRoot();
      final doc = File('${root.path}/docs/EXTERNAL_API.md').readAsStringSync();

      // Security boundary between In-Container SDK and External REST
      expect(doc, contains('In-Container SDK vs. External REST API'));
      expect(doc, contains('window.BodockSDK'));
      expect(doc, contains('BodockDomains.bdmCloudApiBaseUrl'));
      expect(doc, contains(BodockDomains.bdmCloudApiBaseUrl));

      // All BDM Cloud REST endpoints
      for (final endpoint in const <String>[
        '/api/bdm-cloud/files',
        '/api/bdm-cloud/files/:id',
        '/api/bdm-cloud/tbp-links',
        '/api/bdm-cloud/classes/:school/:classId/shared',
      ]) {
        expect(doc, contains(endpoint), reason: 'Missing endpoint in EXTERNAL_API.md: $endpoint');
      }

      // Standard error codes & CORS policy
      for (final token in const <String>[
        'UNAUTHORIZED',
        'FORBIDDEN',
        'BAD_REQUEST',
        'NOT_FOUND',
        'METHOD_NOT_ALLOWED',
        'PAYLOAD_TOO_LARGE',
        'UPSTREAM_ERROR',
        'Access-Control-Allow-Origin',
        'Authorization: Bearer',
        'drive.appdata',
      ]) {
        expect(doc, contains(token), reason: 'Missing contract detail in EXTERNAL_API.md: $token');
      }
    });

    test('BDM Cloud Worker implementation matches documented routes and error codes', () {
      final root = _findRepoRoot();
      final workerSrc = File('${root.path}/tools/bdm_cloud_worker/src/index.js').readAsStringSync();
      final wrangler = File('${root.path}/tools/bdm_cloud_worker/wrangler.toml').readAsStringSync();
      final deployWorkflow =
          File('${root.path}/.github/workflows/deploy-web.yml').readAsStringSync();

      expect(workerSrc, contains('/api/bdm-cloud/files'));
      expect(workerSrc, contains('/api/bdm-cloud/tbp-links'));
      expect(workerSrc, contains(r'^\/api\/bdm-cloud\/files\/([^/]+)$'));
      expect(workerSrc, contains(r'^\/api\/bdm-cloud\/classes\/([^/]+)\/([^/]+)\/shared$'));
      expect(workerSrc, contains('Access-Control-Allow-Origin'));
      expect(workerSrc, contains('Access-Control-Allow-Methods'));
      expect(workerSrc, contains('Access-Control-Allow-Headers'));
      expect(workerSrc, contains('PAYLOAD_TOO_LARGE'));

      expect(wrangler, contains('name = "bodock-bdm-cloud-api"'));
      expect(wrangler, contains('cloud.bodock.753210.xyz'));

      expect(deployWorkflow, contains('tools/bdm_cloud_worker'));
      expect(deployWorkflow, contains('node test_bdm_cloud.mjs'));
    });

    test('bodock-sdk.js has CORS headers configured in both hosting/bodock/_headers and firebase.json', () {
      final root = _findRepoRoot();
      final cfHeaders = File('${root.path}/hosting/bodock/_headers').readAsStringSync();
      expect(cfHeaders, contains('/sdk/*'));
      expect(
        RegExp(r'/sdk/\*[\s\S]*?Access-Control-Allow-Origin:\s*\*').hasMatch(cfHeaders),
        isTrue,
        reason: 'hosting/bodock/_headers must allow cross-origin loading for /sdk/*',
      );

      final firebaseJson =
          jsonDecode(File('${root.path}/firebase.json').readAsStringSync()) as Map<String, dynamic>;
      final hostingSites = firebaseJson['hosting'] as List<dynamic>;
      final bodockSite = hostingSites.cast<Map<String, dynamic>>().firstWhere(
            (site) => site['target'] == 'bodock',
          );
      final headersList = (bodockSite['headers'] as List<dynamic>).cast<Map<String, dynamic>>();
      final sdkRule = headersList.firstWhere(
        (h) => h['source'] == '/sdk/**',
        orElse: () => <String, dynamic>{},
      );
      expect(sdkRule, isNotEmpty, reason: 'firebase.json bodock target must declare /sdk/** headers');
      final sdkHeaders = (sdkRule['headers'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(
        sdkHeaders.any((h) => h['key'] == 'Access-Control-Allow-Origin' && h['value'] == '*'),
        isTrue,
        reason: 'firebase.json /sdk/** must set Access-Control-Allow-Origin: *',
      );
    });
  });
}
