import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('BodockDriveWriteService retry cap & refresh token rotation', () {
    test('executeWithRetry caps huge Retry-After header to maxRetryDelay', () async {
      final delays = <Duration>[];
      var calls = 0;
      final svc = BodockDriveWriteService(
        retryDelay: (d) async => delays.add(d),
      );
      final res = await svc.executeWithRetry(
        maxRetries: 1,
        maxRetryDelay: const Duration(seconds: 15),
        request: () async {
          calls++;
          if (calls == 1) {
            return http.Response('rate limited', 429, headers: {'retry-after': '3600'});
          }
          return http.Response('ok', 200);
        },
      );
      expect(res.statusCode, 200);
      expect(delays, <Duration>[const Duration(seconds: 15)]);
    });

    test('deleteWithCascade propagates rotated refreshToken across child deletions', () async {
      final seenRefreshTokens = <String>[];
      var deleteCalls = 0;
      final client = MockClient((req) async {
        deleteCalls++;
        // Fail 1st and 3rd delete with 401 so refresher runs twice
        if (deleteCalls == 1 || deleteCalls == 3) {
          return http.Response('unauthorized', 401);
        }
        return http.Response('', 204);
      });
      final svc = BodockDriveWriteService(
        httpClient: client,
        customRefresher: (tok) async {
          seenRefreshTokens.add(tok);
          return BodockTokenRefreshResult(
            accessToken: 'access_${seenRefreshTokens.length}',
            expiresInSeconds: 3600,
            refreshToken: 'rotated_${seenRefreshTokens.length}',
          );
        },
      );
      final res = await svc.deleteWithCascade(
        fileId: 'ptr_1',
        accessToken: 'initial_access',
        refreshToken: 'initial_refresh',
        pointerJson: <String, dynamic>{
          'pdfFileId': 'child_pdf_1',
          'penFileId': 'child_pen_2',
        },
      );
      expect(res.ok, isTrue);
      expect(seenRefreshTokens, <String>['initial_refresh', 'rotated_1']);
    });
  });
}
