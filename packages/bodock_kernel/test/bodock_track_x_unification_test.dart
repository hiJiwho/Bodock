import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _resolveRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/apps/bodock_class').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root');
}

void main() {
  group('Track X: bodock_tools removal & single Bo-dock unification', () {
    late Directory root;

    setUpAll(() {
      root = _resolveRepoRoot();
    });

    test('apps/bodock_tools and legacy hosting/bdm/flutter are completely removed', () {
      expect(Directory('${root.path}/apps/bodock_tools').existsSync(), isFalse);
      expect(Directory('${root.path}/hosting/bdm/flutter').existsSync(), isFalse);
    });

    test('build.yml contains zero references to bodock_tools', () {
      final yml = File('${root.path}/.github/workflows/build.yml').readAsStringSync();
      expect(yml.toLowerCase(), isNot(contains('bodock_tools')));
      expect(yml.toLowerCase(), isNot(contains('bodock-tools')));
      expect(yml, isNot(contains('Bo-dock Tools')));
    });

    test('version.json omits downloads.tools and assetlinks omits com.bodock.bodock_tools', () {
      final vj = jsonDecode(
        File('${root.path}/hosting/bdo/kernel/version.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final downloads = vj['downloads'] as Map<String, dynamic>;
      expect(downloads.containsKey('launcher'), isTrue);
      expect(downloads.containsKey('tools'), isFalse);

      final assetlinks = File('${root.path}/hosting/clouddock/.well-known/assetlinks.json')
          .readAsStringSync();
      expect(assetlinks, isNot(contains('com.bodock.bodock_tools')));
    });

    test('hosting/bdm/index.html has no broken /flutter/ link', () {
      final html = File('${root.path}/hosting/bdm/index.html').readAsStringSync();
      expect(html, isNot(contains('href="/flutter/"')));
    });

    test('bodock_class includes ported teacher Google login and deep link service', () {
      expect(
        File('${root.path}/apps/bodock_class/lib/services/deep_link_service.dart').existsSync(),
        isTrue,
      );
      final cockpit = File('${root.path}/apps/bodock_class/lib/features/teacher/cockpit_panel.dart')
          .readAsStringSync();
      expect(cockpit, contains('startTeacherGoogleLogin'));
      final shell = File('${root.path}/apps/bodock_class/lib/screens/bodock_class_shell.dart')
          .readAsStringSync();
      expect(shell, contains('startTeacherGoogleLogin'));
    });
  });
}
