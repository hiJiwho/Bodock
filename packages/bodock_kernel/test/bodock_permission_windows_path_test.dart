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
      expect(BodockPermissionGuard.capabilityForChannel(r'\\'), '');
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

    test('meal-call aliases canonicalize to class-messaging and obey tier policy', () {
      for (final ch in const [
        'meal-call',
        'mealcall',
        'meal_call',
        'meal_calls',
        'eat-call',
        'eatcall',
        'eat_call',
        'eat_calls',
        r'meal-call\latest',
        r'class-msg\send',
      ]) {
        expect(
          BodockPermissionGuard.capabilityForChannel(ch),
          'class-messaging',
          reason: 'channel=$ch',
        );
        expect(
          BodockPermissionGuard.isAllowed(BodockTier.first, ch),
          isTrue,
          reason: 'first tier should access $ch',
        );
        expect(
          BodockPermissionGuard.isAllowed(BodockTier.second, ch),
          isFalse,
          reason: 'second tier must not access $ch',
        );
        expect(
          BodockPermissionGuard.isAllowed(BodockTier.third, ch),
          isFalse,
          reason: 'third tier must not access $ch',
        );
        expect(
          BodockPermissionGuard.isAllowed(BodockTier.system, ch),
          isTrue,
          reason: 'system tier should access $ch',
        );
      }

      // meal-call accessing bare backslash remains strictly denied (no policy weakening).
      expect(
        () => BodockPermissionGuard.enforce(
          callerTier: BodockTier.first,
          callerModuleId: 'meal-call',
          capability: r'\',
        ),
        throwsA(isA<BodockPermissionException>()),
      );
      expect(
        BodockPermissionGuard.capabilityForChannel('meal.today'),
        'neis',
      );
      expect(
        BodockPermissionGuard.isAllowed(BodockTier.second, 'meal.today'),
        isTrue,
      );
    });

    test('callIpc enforces normalized capability checks', () async {
      final bridge = BodockRootBridge();
      bridge.registerIpc('class-messaging.latest', (_) => '{"ok":true}');

      final allowed = await bridge.callIpc(
        'class-messaging.latest',
        '{}',
        BodockTier.first,
        'meal-call',
      );
      expect(allowed, '{"ok":true}');

      expect(
        () => bridge.callIpc(
          r'\\',
          '{}',
          BodockTier.first,
          'meal-call',
        ),
        throwsA(isA<BodockPermissionException>()),
      );
    });
  });
}
