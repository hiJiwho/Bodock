import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _TrackingHttpClient extends http.BaseClient {
  int closeCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    throw UnsupportedError('not used');
  }

  @override
  void close() {
    closeCount++;
    super.close();
  }
}

void main() {
  test('dispose is idempotent on service with internally owned http.Client', () {
    final service = BodockDriveWriteService();
    expect(service.isDisposed, isFalse);

    service.dispose();
    expect(service.isDisposed, isTrue);

    // Second dispose / close alias must not throw.
    service.dispose();
    service.close();
    expect(service.isDisposed, isTrue);
  });

  test('dispose does not close caller-injected http.Client', () {
    final client = _TrackingHttpClient();
    final service = BodockDriveWriteService(httpClient: client);

    service.dispose();
    expect(service.isDisposed, isTrue);
    expect(client.closeCount, 0);

    client.close();
    expect(client.closeCount, 1);
  });
}
