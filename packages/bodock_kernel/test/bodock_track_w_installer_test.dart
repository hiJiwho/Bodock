import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _resolveRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/hosting/install/apps.json').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root containing hosting/install/apps.json');
}

void main() {
  group('Track W unified installer static contracts', () {
    late Directory root;

    setUpAll(() {
      root = _resolveRepoRoot();
    });

    test('required hosting/install and windows_installer files exist', () {
      const requiredFiles = [
        'hosting/install/apps.json',
        'hosting/install/index.html',
        'hosting/install/styles.css',
        'hosting/install/parser.js',
        'hosting/install/app.js',
        'hosting/install/favicon.svg',
        'hosting/install/_headers',
        'hosting/install/install.ps1',
        'hosting/install/install.sh',
        'tools/windows_installer/BodockInstaller.csproj',
        'tools/windows_installer/app.manifest',
        'tools/windows_installer/MainForm.cs',
        'tools/windows_installer/InstallEngine.cs',
        'tools/windows_installer/UrlValidator.cs',
        'docs/INSTALLERS_DEPLOY.md',
      ];
      for (final rel in requiredFiles) {
        expect(
          File('${root.path}/$rel').existsSync(),
          isTrue,
          reason: 'Missing required Track W file: $rel',
        );
      }
    });

    test('apps.json exposes strictly bodock and codock with valid OS matrix', () {
      final raw = File('${root.path}/hosting/install/apps.json').readAsStringSync();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final apps = (decoded['apps'] as List<dynamic>).cast<Map<String, dynamic>>();

      final ids = apps.map((a) => a['id'] as String).toList();
      expect(ids, equals(['bodock', 'codock']));

      final bodock = apps.firstWhere((a) => a['id'] == 'bodock');
      final codock = apps.firstWhere((a) => a['id'] == 'codock');

      expect(bodock['supportedOs'], equals(['windows', 'macos', 'android']));
      expect(codock['supportedOs'], equals(['windows', 'macos']));
      expect((codock['platforms'] as Map<String, dynamic>).containsKey('android'), isFalse);
    });
  });
}
