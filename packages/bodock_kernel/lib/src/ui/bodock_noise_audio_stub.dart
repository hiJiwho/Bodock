/// Non-web stub for live classroom microphone decibel monitoring.
class BodockNoiseAudioMonitor {
  bool get isSupported => false;

  Future<String?> start(void Function(double db) onLevel) async {
    return '현재 환경에서는 실시간 마이크 측정이 지원되지 않습니다. 웹 브라우저에서 마이크 권한을 허용하면 실시간 데시벨을 측정할 수 있습니다.';
  }

  Future<void> stop() async {}
}
