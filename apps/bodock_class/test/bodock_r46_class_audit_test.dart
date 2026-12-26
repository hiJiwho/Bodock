@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/apps/bodock_class/lib').existsSync() &&
        Directory('${dir.path}/packages/bodock_kernel/lib').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate Bodock repo root from ${Directory.current.path}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R46-05 (P2 B5): web_widget_card hardcoded OTP removal & clamp parity', () {
    test('web_widget_card.dart contains zero hardcoded 482917 OTP constants and guards copy button', () {
      final repoRoot = _findRepoRoot();
      final src = File('${repoRoot.path}/apps/bodock_class/lib/widgets/web_widget_card.dart')
          .readAsStringSync();
      expect(src, isNot(contains('482917')));
      expect(src, contains("final rawOtp = m != null ? (m.cloudOtp ?? '------') : '------';"));
      expect(src, contains("final hasLiveOtp = m != null && !rawOtp.contains('-');"));
      expect(src, contains('onTap: (widget.isResizing || !hasLiveOtp)'));
    });

    test('RandomDock _maxStudent clamp ceiling is aligned to 50 across load and adjust paths', () {
      final repoRoot = _findRepoRoot();
      final src = File('${repoRoot.path}/apps/bodock_class/lib/widgets/web_widget_card.dart')
          .readAsStringSync();
      expect(src, isNot(contains('(_maxStudent + delta).clamp(1, 40)')));
      expect(src, contains('(_maxStudent + delta).clamp(1, 50)'));
    });
  });
}
