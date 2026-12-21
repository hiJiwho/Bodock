import 'package:flutter_test/flutter_test.dart';
import 'package:bodock_class/services/deep_link_service.dart';

void main() {
  group('Track AD-2: bodock:// & boardest:// Deep Link Edge Cases', () {
    test('handles case-insensitive schemes and hasSupportedScheme', () {
      expect(BodockDeepLinkService.hasSupportedScheme('BODOCK://clock'), isTrue);
      expect(BodockDeepLinkService.hasSupportedScheme('BoDock://auth'), isTrue);
      expect(BodockDeepLinkService.hasSupportedScheme('BOARDEST://meal'), isTrue);
      expect(BodockDeepLinkService.hasSupportedScheme('https://bodock.web.app'), isFalse);

      final r1 = BodockDeepLinkService.parse('BODOCK://clock?tab=1');
      expect(r1, isNotNull);
      expect(r1!.scheme, 'bodock');
      expect(r1.moduleId, 'mod-clock');
      expect(r1.queryParameters['tab'], '1');

      final r2 = BodockDeepLinkService.parse('BOARDEST://OAuth?code=xyz');
      expect(r2, isNotNull);
      expect(r2!.scheme, 'boardest');
      expect(r2.moduleId, 'mod-clouddock');
      expect(r2.queryParameters['code'], 'xyz');
    });

    test('decodes percent-encoded Korean paths/queries and safely rejects malformed UTF-8 without throwing', () {
      final kr = BodockDeepLinkService.parse(
        'bodock://open/%EA%B8%89%EC%8B%9D?q=%ED%95%9C%EA%B8%80%20%ED%85%8C%EC%8A%A4%ED%8A%B8',
      );
      expect(kr, isNotNull);
      expect(kr!.moduleId, '급식');
      expect(kr.queryParameters['q'], '한글 테스트');

      // Malformed UTF-8 percent sequences must return null instead of throwing FormatException
      expect(BodockDeepLinkService.parse('bodock://open/%E0%A4%A'), isNull);
      expect(BodockDeepLinkService.parse('bodock://open/%EA%B8'), isNull);
      expect(BodockDeepLinkService.parse('bodock://auth?code=%E0%A4%A'), isNull);
      expect(
        BodockDeepLinkService.extractInitialDeepLinkArg(['--flag', 'bodock://open/%E0%A4%A']),
        isNull,
      );
    });

    test('fixes triple-slash bodock:///open/<module> and protects auth hosts from ?module= hijacking', () {
      final triple = BodockDeepLinkService.parse('bodock:///open/clock');
      expect(triple, isNotNull);
      expect(triple!.action, 'open');
      expect(triple.moduleId, 'mod-clock');

      // ?module= must NOT hijack bodock://auth away from mod-clouddock, and '+' in OAuth code must be preserved
      final auth = BodockDeepLinkService.parse(
        'bodock://auth?code=abc+def/123&state=s+1&module=mod-teacher',
      );
      expect(auth, isNotNull);
      expect(auth!.moduleId, 'mod-clouddock');
      expect(auth.queryParameters['code'], 'abc+def/123');
      expect(auth.queryParameters['state'], 's+1');
    });

    test('unknown routes safely produce null target module when host is unrecognized', () {
      final unknown = BodockDeepLinkService.parse('bodock://totally_unknown_host');
      expect(unknown, isNotNull);
      expect(unknown!.moduleId, isNull);
      expect(
        BodockDeepLinkService.resolveTargetModule(unknown, userRole: 'classroom'),
        isNull,
      );
    });

    test('BodockDeepLinkDeduplicator suppresses duplicate events inside window and accepts after window', () {
      var now = DateTime(2026, 12, 21, 12, 0, 0);
      final dedup = BodockDeepLinkDeduplicator(
        window: const Duration(seconds: 2),
        clock: () => now,
      );
      expect(dedup.shouldAccept('bodock://auth?code=1'), isTrue);
      expect(dedup.shouldAccept('bodock://auth?code=1'), isFalse);
      expect(dedup.shouldAccept('bodock://clock'), isTrue);

      now = now.add(const Duration(seconds: 3));
      expect(dedup.shouldAccept('bodock://clock'), isTrue);
    });
  });
}
