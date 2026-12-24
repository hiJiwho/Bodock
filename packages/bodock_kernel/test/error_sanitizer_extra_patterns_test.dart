import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockErrorSanitizer extended secret redaction', () {
    test('redacts URL credentials, headers, and extra query/JSON secret keys',
        () {
      const raw =
          'GET https://teacher:s3cr3tPass@example.com/api?client_secret=cs_999&session_token=st_888 '
          'Authorization: Basic dXNlcjpwYXNz '
          'x-goog-api-key: AIzaSyTestKey123 '
          '{"api_key": "k_111", "clientSecret": "cs_222", "sessionToken": "st_333"}';

      final sanitized = BodockErrorSanitizer.sanitize(raw);

      expect(sanitized, isNot(contains('s3cr3tPass')));
      expect(sanitized, isNot(contains('cs_999')));
      expect(sanitized, isNot(contains('st_888')));
      expect(sanitized, isNot(contains('dXNlcjpwYXNz')));
      expect(sanitized, isNot(contains('AIzaSyTestKey123')));
      expect(sanitized, isNot(contains('k_111')));
      expect(sanitized, isNot(contains('cs_222')));
      expect(sanitized, isNot(contains('st_333')));

      expect(sanitized, contains('https://***@example.com/api'));
      expect(sanitized, contains('client_secret=***'));
      expect(sanitized, contains('session_token=***'));
      expect(sanitized, contains('Basic ***'));
      expect(sanitized, contains('x-goog-api-key: ***'));
      expect(sanitized, contains('"api_key": "***"'));
      expect(sanitized, contains('"clientSecret": "***"'));
      expect(sanitized, contains('"sessionToken": "***"'));
    });

    test('preserves normal URLs and status messages without false positives',
        () {
      const safe =
          'HTTP 503 fetching https://example.com/meals?code=503&date=20261224';
      expect(BodockErrorSanitizer.sanitize(safe), safe);
    });
  });
}
