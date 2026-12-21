import 'package:flutter_test/flutter_test.dart';
import 'package:bodock_class/services/deep_link_service.dart';

void main() {
  group('BodockDeepLinkService (ported into bodock_class)', () {
    test('parses bodock:// and legacy boardest:// aliases', () {
      final meal = BodockDeepLinkService.parse('bodock://mealcall');
      expect(meal, isNotNull);
      expect(meal!.scheme, 'bodock');
      expect(meal.moduleId, 'mod-mealcall-teacher');

      final oauth = BodockDeepLinkService.parse('boardest://oauth?code=abc');
      expect(oauth, isNotNull);
      expect(oauth!.scheme, 'boardest');
      expect(oauth.action, 'oauth');
      expect(oauth.moduleId, 'mod-clouddock');
      expect(oauth.queryParameters['code'], 'abc');

      final explicit = BodockDeepLinkService.parse('bodock://open?module=mod-pendock');
      expect(explicit, isNotNull);
      expect(explicit!.moduleId, 'mod-pendock');
    });

    test('rejects unsupported schemes and empty URIs', () {
      expect(BodockDeepLinkService.parse(''), isNull);
      expect(BodockDeepLinkService.parse('https://example.com'), isNull);
      expect(BodockDeepLinkService.parse('javascript:alert(1)'), isNull);
    });
  });
}
