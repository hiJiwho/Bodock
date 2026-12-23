/// Non-web stub for live classroom microphone decibel monitoring.
class BodockNoiseAudioMonitor {
  bool get isSupported => false;

  Future<String?> start(void Function(double db) onLevel) async {
    return '현재 데스크톱/앱 환경에서는 실시간 마이크 측정이 지원되지 않습니다. 운영체제의 마이크 장치 연결 및 권한을 확인하거나 아래 테스트 버튼으로 소음 알림을 시연할 수 있습니다.';
  }

  Future<void> stop() async {}
}
