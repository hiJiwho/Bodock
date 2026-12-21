import 'package:bodock_teacher_web/models/teacher_console_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('N-2 TeacherSession single-flight refresh & expiry signaling', () {
    test('coalesces concurrent 401 refreshes into a single refresh call',
        () async {
      var refreshCalls = 0;
      final coordinator = TeacherAuthRefreshCoordinator(
        initialToken: 'expired_tok',
      );
      final session = TeacherSession(
        rtdbAuthToken: 'expired_tok',
        authCoordinator: coordinator,
        onRefreshAuthToken: () async {
          refreshCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 30));
          return 'fresh_tok';
        },
      );

      final client = MockClient((req) async {
        final auth = req.url.queryParameters['auth'];
        if (auth == 'fresh_tok') {
          return http.Response('{"ok":true}', 200);
        }
        return http.Response('{"error":"Unauthorized"}', 401);
      });

      final responses = await Future.wait([
        session.rtdbRequestWithRetry(
          client,
          method: 'GET',
          relativePath: 'messages/s/1-1/latest.json',
        ),
        session.rtdbRequestWithRetry(
          client,
          method: 'GET',
          relativePath: 'eat_calls/s_1_1.json',
        ),
      ]);

      expect(refreshCalls, 1);
      expect(responses[0].statusCode, 200);
      expect(responses[1].statusCode, 200);
      expect(session.activeRtdbAuthToken, 'fresh_tok');
      expect(session.needsReauthListenable.value, isFalse);
    });

    test('sets needsReauth and invokes onAuthExpired when refresh fails',
        () async {
      var expiredNotified = false;
      final coordinator = TeacherAuthRefreshCoordinator(
        initialToken: 'expired_tok',
      );
      final session = TeacherSession(
        rtdbAuthToken: 'expired_tok',
        authCoordinator: coordinator,
        onRefreshAuthToken: () async => null,
        onAuthExpired: () => expiredNotified = true,
      );

      final client = MockClient((req) async {
        return http.Response('{"error":"Unauthorized"}', 401);
      });

      final resp = await session.rtdbRequestWithRetry(
        client,
        method: 'PUT',
        relativePath: 'messages/s/1-1/latest.json',
        body: '{}',
      );

      expect(resp.statusCode, 401);
      expect(expiredNotified, isTrue);
      expect(session.needsReauthListenable.value, isTrue);
    });

    test('sets needsReauth when retried request still returns 403', () async {
      var expiredNotified = false;
      final session = TeacherSession(
        rtdbAuthToken: 'old_tok',
        onRefreshAuthToken: () async => 'still_forbidden_tok',
        onAuthExpired: () => expiredNotified = true,
      );

      final client = MockClient((req) async {
        return http.Response('{"error":"Permission denied"}', 403);
      });

      final resp = await session.rtdbRequestWithRetry(
        client,
        method: 'PATCH',
        relativePath: 'eat_calls/s_1_1.json',
        body: '{}',
      );

      expect(resp.statusCode, 403);
      expect(expiredNotified, isTrue);
      expect(session.needsReauthListenable.value, isTrue);
    });
  });
}
