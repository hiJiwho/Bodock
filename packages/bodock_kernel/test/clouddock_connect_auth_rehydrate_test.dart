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

  test('clouddock/connect gates initial RTDB hydrate on auth.currentUser, re-hydrates onAuthStateChanged, and clarifies 401 on manual retry', () {
    final html = File('${repoRoot.path}/hosting/clouddock/connect/index.html')
        .readAsStringSync();

    expect(html, contains('if (res.status === 401) {'));
    expect(
      html,
      contains(
        'setStatus("error", "세션 상태는 Google 로그인 후에 확인할 수 있습니다. 먼저 Google 로그인을 진행해 주세요.");',
      ),
    );
    expect(html, contains('if (sessionKey && auth.currentUser) {'));
    expect(html, contains('auth.onAuthStateChanged((user) => {'));
    expect(
      html,
      contains('if (user && sessionKey && !isCompleted && !isRejected) {'),
    );
  });
}
