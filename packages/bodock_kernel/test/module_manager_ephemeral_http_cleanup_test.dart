import 'dart:async';

import 'package:bodock_kernel/src/runtime/bodock_module_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _TrackingClient extends http.BaseClient {
  _TrackingClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest req) _handler;
  int closeCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _handler(request);

  @override
  void close() {
    closeCount++;
    super.close();
  }
}

void main() {
  group('BodockModuleManager ephemeral HTTP client cleanup', () {
    tearDown(() {
      bodockModuleManagerEphemeralClientFactoryForTest = null;
    });

    test('closes ephemeral HTTP client when request times out', () async {
      late _TrackingClient created;
      bodockModuleManagerEphemeralClientFactoryForTest = () {
        created = _TrackingClient(
          (_) => Completer<http.StreamedResponse>().future,
        );
        return created;
      };

      await expectLater(
        runWithEphemeralHttpClientForTest(
          null,
          const Duration(milliseconds: 50),
          (c) => c.get(Uri.parse('https://example.com/slow')),
        ),
        throwsA(isA<TimeoutException>()),
      );

      expect(created.closeCount, equals(1));
    });

    test('does not close caller-injected HTTP client', () async {
      final injected = _TrackingClient((_) async {
        return http.StreamedResponse(
          Stream<List<int>>.value('ok'.codeUnits),
          200,
        );
      });

      final resp = await runWithEphemeralHttpClientForTest(
        injected,
        const Duration(seconds: 2),
        (c) => c.get(Uri.parse('https://example.com/ok')),
      );

      expect(resp.statusCode, equals(200));
      expect(resp.body, equals('ok'));
      expect(injected.closeCount, equals(0));
    });
  });
}
