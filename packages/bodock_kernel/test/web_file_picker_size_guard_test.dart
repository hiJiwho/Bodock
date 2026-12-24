import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  test('bodockWebPickFile checks file.size > maxBytes before FileReader allocates memory', () {
    final webSrc = File(
      '${repoRoot.path}/packages/bodock_kernel/lib/src/runtime/bodock_web_platform_web.dart',
    ).readAsStringSync();
    final stubSrc = File(
      '${repoRoot.path}/packages/bodock_kernel/lib/src/runtime/bodock_web_platform_stub.dart',
    ).readAsStringSync();

    expect(webSrc, contains('int maxBytes = 64 * 1024 * 1024'));
    expect(stubSrc, contains('int maxBytes = 64 * 1024 * 1024'));
    expect(webSrc, contains('if (file.size > maxBytes) {'));
    expect(webSrc, contains('BodockBdmPackageErrorCodes.tooLarge'));
    expect(
      webSrc.indexOf('if (file.size > maxBytes) {'),
      lessThan(webSrc.indexOf('final reader = html.FileReader();')),
    );
  });
}
