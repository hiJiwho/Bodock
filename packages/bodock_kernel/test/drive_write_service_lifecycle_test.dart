import 'dart:async';
import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _CountingClient extends http.BaseClient {
  _CountingClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest req) _handler;
  int sendCount = 0;
  int closeCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sendCount++;
    return _handler(request);
  }

  @override
  void close() {
    closeCount++;
    super.close();
  }
}

void main() {
  group('BodockDriveWriteService lifecycle & refresh deduplication', () {
    test('close()/dispose() is idempotent and does not close injected client',
        () {
      final injected = _CountingClient((_) async {
        return http.StreamedResponse(const Stream.empty(), 200);
      });
      final service = BodockDriveWriteService(httpClient: injected);
      expect(service.isClosed, isFalse);

      service.close();
      service.dispose();
      expect(service.isClosed, isTrue);
      expect(injected.closeCount, equals(0));
    });

    test('close() marks internally-owned client service closed idempotently',
        () {
      final service = BodockDriveWriteService();
      expect(service.isClosed, isFalse);
      service.dispose();
      service.close();
      expect(service.isClosed, isTrue);
    });

    test(
        'deduplicates concurrent refreshAccessToken calls for the same refresh token',
        () async {
      final gate = Completer<void>();
      final client = _CountingClient((req) async {
        await gate.future;
        final body = jsonEncode({
          'accessToken': 'fresh-tok-123',
          'expiresIn': 3600,
        });
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(body)),
          200,
        );
      });

      final service = BodockDriveWriteService(httpClient: client);
      final f1 = service.refreshAccessToken('rt-same');
      final f2 = service.refreshAccessToken('rt-same');
      final f3 = service.refreshAccessToken('  rt-same  ');

      gate.complete();
      final results = await Future.wait([f1, f2, f3]);

      expect(client.sendCount, equals(1));
      for (final res in results) {
        expect(res?.accessToken, equals('fresh-tok-123'));
      }

      // Subsequent refresh after completion should issue a fresh request.
      final next = await service.refreshAccessToken('rt-same');
      expect(next?.accessToken, equals('fresh-tok-123'));
      expect(client.sendCount, equals(2));
    });
  });
}
