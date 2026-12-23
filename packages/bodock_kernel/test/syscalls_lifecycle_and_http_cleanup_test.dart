import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _TrackingClient extends http.BaseClient {
  _TrackingClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
      _handler;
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
  group('BodockSyscalls HTTP cleanup & dispose hardening', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('closes ephemeral HTTP client even when netFetch times out', () async {
      final syscalls = BodockSyscalls();
      late _TrackingClient created;
      syscalls.ephemeralHttpClientFactory = () {
        created = _TrackingClient((_) => Completer<http.StreamedResponse>().future);
        return created;
      };

      await expectLater(
        syscalls.netFetch(
          'https://example.com/slow',
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<TimeoutException>()),
      );

      expect(created.closeCount, equals(1));
      syscalls.dispose();
    });

    test('does not close caller-injected httpClientOverride', () async {
      final syscalls = BodockSyscalls();
      final injected = _TrackingClient((_) async {
        return http.StreamedResponse(
          Stream<List<int>>.value('ok'.codeUnits),
          200,
        );
      });
      syscalls.httpClientOverride = injected;

      final res = await syscalls.netFetch('https://example.com/ok');
      expect(res['status'], equals(200));
      expect(res['body'], equals('ok'));
      expect(injected.closeCount, equals(0));
      syscalls.dispose();
    });

    test('dispose closes kvChanges stream idempotently and post-dispose writes stay safe',
        () async {
      final syscalls = BodockSyscalls();
      var doneFired = false;
      final sub = syscalls.kvChanges.listen(
        (_) {},
        onDone: () => doneFired = true,
      );

      syscalls.dispose();
      syscalls.dispose(); // idempotent
      await Future<void>.delayed(Duration.zero);

      expect(doneFired, isTrue);

      // Post-dispose KV writes and external notifications must not throw.
      await syscalls.kvSet('ns', 'k', 'v');
      syscalls.notifyKvExternalChange('ns', 'k');
      await syscalls.kvRemove('ns', 'k');
      await sub.cancel();
    });
  });
}
