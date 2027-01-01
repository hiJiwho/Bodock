import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/.github/workflows').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  test('build.yml uses top-level contents: read and scopes contents: write to publish-latest-release', () {
    final yml = File('${repoRoot.path}/.github/workflows/build.yml').readAsStringSync();
    expect(yml, contains('permissions:\n  contents: read\n'));
    expect(yml.contains('\npermissions:\n  contents: write\n'), isFalse);
    expect(
      RegExp(r'  publish-latest-release:[\s\S]*?    permissions:\n      contents: write\n')
          .hasMatch(yml),
      isTrue,
    );
  });

  test('ci-bodock-web.yml, ci-codock-web.yml, cd-bodock-hosting.yml, and retired deploy-web.yml use least-privilege contents: read', () {
    for (final name in ['ci-bodock-web.yml', 'ci-codock-web.yml', 'cd-bodock-hosting.yml', 'deploy-web.yml']) {
      final yml = File('${repoRoot.path}/.github/workflows/$name').readAsStringSync();
      expect(yml, contains('permissions:\n  contents: read\n'), reason: '$name top-level permissions');
      expect(yml.contains('contents: write'), isFalse, reason: '$name must never request contents: write');
    }
  });
}
