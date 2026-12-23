import 'package:bodock_kernel/src/ui/bodock_noise_audio_stub.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('S-3: non-web NoiseDock stub does not tell desktop users to use web browser mic permissions', () async {
    final monitor = BodockNoiseAudioMonitor();
    expect(monitor.isSupported, isFalse);
    final msg = await monitor.start((_) {});
    expect(msg, isNotNull);
    expect(msg, contains('데스크톱/앱 환경'));
    expect(msg, isNot(contains('웹 브라우저')));
  });
}
