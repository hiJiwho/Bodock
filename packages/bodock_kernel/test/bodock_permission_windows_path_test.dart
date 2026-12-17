import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockPermissionGuard Windows path normalization', () {
    test('normalizes Windows drive path to fs capability (system-only)', () {
      const winPath = r'C:\Users\jiwho\x.txt';
      expect(BodockPermissionGuard.capabilityForChannel(winPath), 'fs');
      expect(
        BodockPermissionGuard.isAllowed(BodockTier.system, winPath),
        isTrue,
      );
      expect(
        BodockPermissionGuard.isAllowed(BodockTier.first, winPath),
        isFalse,
      );
      expect(
        () => BodockPermissionGuard.enforce(
          callerTier: BodockTier.first,
          callerModuleId: 'assessment',
          capability: winPath,
        ),
        throwsA(isA<BodockPermissionException>()),
      );
    });

    test('normalizes backslash-separated IPC channels', () {
      expect(
        BodockPermissionGuard.capabilityForChannel(r'sys-school\getProfile'),
        'school',
      );
      expect(
        BodockPermissionGuard.isAllowed(
          BodockTier.first,
          r'sys-school\getProfile',
        ),
        isTrue,
      );
      expect(
        BodockPermissionGuard.capabilityForChannel(r'kv\get'),
        'kv',
      );
      expect(
        BodockPermissionGuard.capabilityForChannel(r'assessment\items'),
        'assessment',
      );
    });

    test('rejects bare backslash without escalating privileges', () {
      expect(BodockPermissionGuard.capabilityForChannel(r'\'), '');
      expect(BodockPermissionGuard.capabilityForChannel(r'///'), '');
      expect(BodockPermissionGuard.isAllowed(BodockTier.first, r'\'), isFalse);
      expect(
        () => BodockPermissionGuard.enforce(
          callerTier: BodockTier.first,
          callerModuleId: 'assessment',
          capability: r'\',
        ),
        throwsA(isA<BodockPermissionException>()),
      );
    });
  });
}
