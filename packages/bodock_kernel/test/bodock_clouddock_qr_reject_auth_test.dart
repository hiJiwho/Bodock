import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/hosting/clouddock/connect/index.html').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();
  final connectHtml = File('${repoRoot.path}/hosting/clouddock/connect/index.html')
      .readAsStringSync();

  group('hosting/clouddock/connect handleQrReject auth guard (BDK-R3-07)', () {
    test('prompts ensureGoogleSignIn when unauthenticated before PATCHing rejected status', () {
      final start = connectHtml.indexOf('async function handleQrReject()');
      expect(start, isNonNegative);
      final end = connectHtml.indexOf('function decodeSteganoOtp', start);
      expect(end, greaterThan(start));
      final fnBody = connectHtml.substring(start, end);

      final signInIdx = fnBody.indexOf('await ensureGoogleSignIn(false)');
      final writeIdx = fnBody.indexOf('await writeRtdbSession(sessionKey');

      expect(fnBody, contains('if (!auth || !auth.currentUser)'));
      expect(signInIdx, isNonNegative);
      expect(writeIdx, greaterThan(signInIdx));
    });
  });
}
