import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _StallingProbeClient extends http.BaseClient {
  int closeCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    return Completer<http.StreamedResponse>().future;
  }

  @override
  void close() {
    closeCount++;
    super.close();
  }
}

void main() {
  group('BodockConnectivityService single-flight & HTTP cleanup hardening', () {
    test(
        'concurrent checkNow calls await the same in-flight probe and share its true result',
        () async {
      final gate = Completer<bool>();
      var probeCalls = 0;
      final svc = BodockConnectivityService(
        enablePeriodicProbe: false,
        probeOverride: () {
          probeCalls++;
          return gate.future;
        },
      );

      // Start offline so stale isOnline would have returned false.
      svc.reportFailure(source: 'test', immediate: true);
      expect(svc.isOffline, isTrue);

      final f1 = svc.checkNow();
      final f2 = svc.checkNow();
      final f3 = svc.checkNow();

      gate.complete(true);
      final results = await Future.wait([f1, f2, f3]);

      expect(probeCalls, equals(1));
      expect(results, equals([true, true, true]));
      expect(svc.isOnline, isTrue);

      svc.dispose();
    });

    test('closes probe HTTP client even when probe times out', () async {
      late _StallingProbeClient created;
      final svc = BodockConnectivityService(
        enablePeriodicProbe: false,
        probeTimeout: const Duration(milliseconds: 50),
        httpClientFactory: () {
          created = _StallingProbeClient();
          return created;
        },
      );

      final ok = await svc.checkNow();
      expect(ok, isFalse);
      expect(created.closeCount, equals(1));
      expect(svc.isOffline, isTrue);

      svc.dispose();
    });
  });
}
