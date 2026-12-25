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

  test('deploy-web.yml uses least-privilege contents: read at top-level and on deploy-firebase', () {
    final yml = File('${repoRoot.path}/.github/workflows/deploy-web.yml').readAsStringSync();
    expect(yml, contains('permissions:\n  contents: read\n'));
    expect(yml.contains('\npermissions:\n  contents: write\n'), isFalse);
    expect(yml.contains('contents: write'), isFalse);
    expect(
      RegExp(r'  deploy-firebase:[\s\S]*?    permissions:\n      contents: read\n')
          .hasMatch(yml),
      isTrue,
    );
  });
}
