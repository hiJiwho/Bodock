import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Directory repoRoot() {
    var dir = Directory.current;
    while (!File('${dir.path}/firebase.json').existsSync() &&
        dir.parent.path != dir.path) {
      dir = dir.parent;
    }
    return dir;
  }

  group('Firebase Web App ID separation & deprecated Bo-dock Web removal', () {
    const deprecatedBoDockWebId = '4fca703c21ce8e3719c705';
    const bodockMainWebAppId = '1:502474443872:web:4c400aea1557e15519c705';
    const codockMainWebAppId = '1:502474443872:web:78b5911745c2be2b19c705';

    test('No source, hosting, workflow, or SDK file references deprecated Bo-dock Web app ID', () {
      final root = repoRoot();
      final dirsToScan = <String>[
        'hosting',
        'packages',
        'apps',
        'functions',
        'sdk',
        '.github',
      ];
      final violations = <String>[];

      for (final relDir in dirsToScan) {
        final dir = Directory('${root.path}/$relDir');
        if (!dir.existsSync()) continue;
        for (final entity in dir.listSync(recursive: true)) {
          if (entity is! File) continue;
          final path = entity.path;
          if (path.contains('/.dart_tool/') ||
              path.contains('/build/') ||
              path.contains('/node_modules/') ||
              path.endsWith('bodock_firebase_web_app_id_guard_test.dart')) {
            continue;
          }
          try {
            final content = entity.readAsStringSync();
            if (content.contains(deprecatedBoDockWebId)) {
              violations.add(path.replaceFirst('${root.path}/', ''));
            }
          } catch (_) {
            // Skip binary files.
          }
        }
      }

      expect(
        violations,
        isEmpty,
        reason: 'Deprecated Bo-dock Web appId ($deprecatedBoDockWebId) must not be referenced anywhere.',
      );
    });

    test('hosting/bodock-admin uses only bodock main web appId', () {
      final root = repoRoot();
      final adminHtml =
          File('${root.path}/hosting/bodock-admin/index.html').readAsStringSync();
      expect(adminHtml, contains(bodockMainWebAppId));
      expect(adminHtml, isNot(contains(codockMainWebAppId)));
      expect(adminHtml, isNot(contains(deprecatedBoDockWebId)));
    });

    test('hosting/bodock-login cleanly separates bodock and codock web appIds before initializeApp', () {
      final root = repoRoot();
      final loginHtml =
          File('${root.path}/hosting/bodock-login/index.html').readAsStringSync();
      expect(loginHtml, contains('BODOCK_FIREBASE_APP_ID = "$bodockMainWebAppId"'));
      expect(loginHtml, contains('CODOCK_FIREBASE_APP_ID = "$codockMainWebAppId"'));
      expect(
        loginHtml,
        contains('appId: isCodockApp ? CODOCK_FIREBASE_APP_ID : BODOCK_FIREBASE_APP_ID'),
      );
      expect(loginHtml, isNot(contains(deprecatedBoDockWebId)));
      final initIdx = loginHtml.indexOf('firebase.initializeApp(firebaseConfig)');
      final isCodockIdx = loginHtml.indexOf('const isCodockApp =');
      expect(isCodockIdx, greaterThan(0));
      expect(initIdx, greaterThan(isCodockIdx));
    });
  });
}
