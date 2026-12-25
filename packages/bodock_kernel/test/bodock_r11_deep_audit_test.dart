import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/hosting/bdo/index.html').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  group('BDK-R10-05: hosting/bdo rejects legacy query-param OAuth tokens', () {
    final html =
        File('${repoRoot.path}/hosting/bdo/index.html').readAsStringSync();

    test('accepts OAuth tokens only from hash fragment and warns on query tokens', () {
      expect(html, contains('const hasLegacyQueryToken ='));
      expect(
        html,
        contains(
          'Deprecated query-param OAuth token ignored; use URL hash fragment (#token=...).',
        ),
      );
      expect(
        html,
        isNot(
          contains(
            "h.get('token') || h.get('accessToken') || h.get('access_token') || p.get('token')",
          ),
        ),
      );
      expect(html, contains("history.replaceState({}, '', location.pathname);"));
    });
  });

  group('BDK-R10-06: BodockAbSlotStore.removeModule logs failures', () {
    final src = File(
      '${repoRoot.path}/packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart',
    ).readAsStringSync();

    test('logs slot delete and _persistIndex errors via debugPrint', () {
      expect(src, contains('Failed to delete slot'));
      expect(src, contains('Failed to delete legacy slot'));
      expect(src, contains('Failed to persist index after removeModule'));
    });
  });

  group('BDK-R10-07 & R10-08: deprecated teacher web apps removed in R35', () {
    test('bodock_teacher_web and boteach directories are removed', () {
      expect(Directory('${repoRoot.path}/apps/bodock_teacher_web').existsSync(), isFalse);
      expect(Directory('${repoRoot.path}/apps/boteach').existsSync(), isFalse);
    });
  });

  group('BDK-R11-03: second-tier clipboard.write permission parity', () {
    test('BodockPermissionGuard allows os.clipboard for second and denies for third', () {
      expect(
        BodockPermissionGuard.isAllowed(BodockTier.second, 'os.clipboard'),
        isTrue,
      );
      expect(
        BodockPermissionGuard.isAllowed(BodockTier.third, 'os.clipboard'),
        isFalse,
      );
    });

    test('invokeBridgeSync clipboard.write succeeds for tier=second and denies tier=third', () {
      TestWidgetsFlutterBinding.ensureInitialized();
      final bridge = BodockRootBridge();

      final secondRes = bridge.invokeBridgeSync(
        'clipboard.write',
        '{"text":"hello-second"}',
        callerTier: BodockTier.second,
        callerModuleId: 'codock-gen-mod',
      );
      expect(secondRes, contains('"ok":true'));

      final thirdRes = bridge.invokeBridgeSync(
        'clipboard.write',
        '{"text":"blocked-third"}',
        callerTier: BodockTier.third,
        callerModuleId: 'third-web-mod',
      );
      expect(thirdRes, contains('"ok":false'));
      expect(thirdRes, contains('BodockPermissionException'));
      expect(thirdRes, contains('capability=os.clipboard'));
    });
  });
}
