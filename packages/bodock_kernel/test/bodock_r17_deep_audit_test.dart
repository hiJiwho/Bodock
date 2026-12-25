import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/hosting/bdm').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();
  final emptyCatchRe = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');

  group('BDK-R16-01: hosting/bdm/index.html fetchWithTimeout coverage', () {
    test('defines fetchWithTimeout and wraps all remaining RTDB/NEIS fetches', () {
      final src = File('${repoRoot.path}/hosting/bdm/index.html')
          .readAsStringSync();

      expect(src, contains('async function fetchWithTimeout('));
      expect(src, contains(r'fetchWithTimeout(`${RTDB_BASE}/qr_sessions/'));
      expect(src, contains(r'fetchWithTimeout(`https://open.neis.go.kr/hub/mealServiceDietInfo'));
      expect(src, contains(r'fetchWithTimeout(`${RTDB_BASE}/eat_calls/${roomKey}.json${mealAuth}`'));
      expect(src, contains(r'fetchWithTimeout(`${RTDB_BASE}/messages/${msgPath}/latest.json`)'));
      expect(src, contains(r'fetchWithTimeout(`${RTDB_BASE}/eat_calls/${roomKey}.json`)'));
      expect(src, contains(r'fetchWithTimeout(`${RTDB_BASE}/messages/${msgPath}/latest.json${msgAuth}`'));
      expect(src, contains(r'fetchWithTimeout(`${RTDB_BASE}/${node}.json${rtdbAuth}`'));
    });
  });

  group('BDK-R16-03: core hosting auth/SDK/boteach files have zero empty catch blocks', () {
    const zeroEmptyCatchFiles = [
      'hosting/bodock-login/index.html',
      'hosting/bodock-login/sso.html',
      'hosting/bodock-login/sso-client.js',
      'hosting/bodock/sdk/bodock-sdk.js',
      'hosting/bodock/sdk/bodock-cli.mjs',
      'hosting/boteach/index.html',
      'hosting/clouddock/connect/index.html',
    ];

    for (final relPath in zeroEmptyCatchFiles) {
      test('$relPath has 0 empty catch blocks', () {
        final src = File('${repoRoot.path}/$relPath').readAsStringSync();
        final match = emptyCatchRe.firstMatch(src);
        expect(
          match,
          isNull,
          reason: '$relPath still contains empty catch: ${match?.group(0)}',
        );
      });
    }
  });

  group('BDK-R16-02: focused bodock_module_manager.dart curation catch logging', () {
    test('favorites and recents persistence catches emit debugPrint diagnostics', () {
      final src = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
      ).readAsStringSync();

      expect(src, contains('[BodockModuleManager] Failed to persist favorite modules:'));
      expect(src, contains('[BodockModuleManager] Failed to persist recent modules:'));
    });
  });
}
