import 'package:flutter_test/flutter_test.dart';
import 'package:bodock_class/services/deep_link_service.dart';

void main() {
  group('BodockDeepLinkService role boundary & clock skew hardening', () {
    test('blocks uppercase and alias teacher-only modules for classroom role', () {
      const blockedUris = <String>[
        'bodock://open?module=MOD-TEACHER',
        'bodock://open?module=Mod-Assessment-Teacher',
        'bodock://open?module=teacher',
        'bodock://open?module=mealcall',
        'bodock://msg',
        'bodock://open?module=mod-msgdock-teacher',
      ];

      for (final raw in blockedUris) {
        final route = BodockDeepLinkService.parse(raw);
        expect(route, isNotNull, reason: 'should parse $raw');
        expect(
          BodockDeepLinkService.resolveTargetModule(route!, userRole: 'class'),
          isNull,
          reason: '$raw must be blocked for class role',
        );
        expect(
          BodockDeepLinkService.resolveTargetModule(route, userRole: 'teacher'),
          isNotNull,
          reason: '$raw must be allowed for teacher role',
        );
      }
    });

    test('deduplicator does not drop events when system clock moves backwards', () {
      var now = DateTime(2026, 12, 24, 10, 0, 10);
      final dedup = BodockDeepLinkDeduplicator(
        window: const Duration(seconds: 2),
        clock: () => now,
      );

      expect(dedup.shouldAccept('bodock://clock'), isTrue);
      // Within window (1s later) -> dropped.
      now = DateTime(2026, 12, 24, 10, 0, 11);
      expect(dedup.shouldAccept('bodock://clock'), isFalse);

      // Clock jumps backwards by 30s (e.g. NTP adjustment) -> must NOT drop.
      now = DateTime(2026, 12, 24, 9, 59, 40);
      expect(dedup.shouldAccept('bodock://clock'), isTrue);
    });
  });
}
