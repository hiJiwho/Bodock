import 'package:bodock_class/services/deep_link_service.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Track AA-4: Deep link auth routing & LauncherEngineClient JSON safety', () {
    test('bodock://auth, oauth, and connect map to mod-clouddock and preserve query params', () {
      final authRoute = BodockDeepLinkService.parse(
        'bodock://auth?provider=google&code=abc123',
      );
      expect(authRoute, isNotNull);
      expect(authRoute!.moduleId, 'mod-clouddock');
      expect(authRoute.queryParameters['provider'], 'google');
      expect(authRoute.queryParameters['code'], 'abc123');

      final oauthRoute = BodockDeepLinkService.parse('bodock://oauth?state=xyz');
      expect(oauthRoute, isNotNull);
      expect(oauthRoute!.moduleId, 'mod-clouddock');

      final connectRoute = BodockDeepLinkService.parse(
        'boardest://connect?token=tok_1',
      );
      expect(connectRoute, isNotNull);
      expect(connectRoute!.moduleId, 'mod-clouddock');
      expect(connectRoute.queryParameters['token'], 'tok_1');
    });

    test('LauncherEngineClient falls back cleanly on malformed JSON transport output', () async {
      final client = LauncherEngineClient(
        rpcTransport: (_) async => '<<<not valid json>>>',
        enableProcessSpawn: false,
      );
      final state = await client.connect();
      expect(state.items, isNotEmpty);
    });
  });
}
