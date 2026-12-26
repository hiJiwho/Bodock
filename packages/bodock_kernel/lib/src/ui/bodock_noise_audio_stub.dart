/// Common port for live classroom microphone decibel monitoring.
abstract interface class BodockNoiseAudioMonitorPort {
  bool get isSupported;

  Future<String?> start(
    void Function(double db) onLevel, {
    void Function(String message)? onError,
  });

  Future<void> stop();
}

/// Non-web stub for live classroom microphone decibel monitoring.
class BodockNoiseAudioMonitor implements BodockNoiseAudioMonitorPort {
  @override
  bool get isSupported => false;

  @override
  Future<String?> start(
    void Function(double db) onLevel, {
    void Function(String message)? onError,
  }) async {
    return '현재 데스크톱/앱 환경에서는 실시간 마이크 측정이 지원되지 않습니다. 운영체제의 마이크 장치 연결 및 권한을 확인하거나 아래 테스트 버튼으로 소음 알림을 시연할 수 있습니다.';
  }

  @override
  Future<void> stop() async {}
}
