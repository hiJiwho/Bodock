import 'platform_io_types.dart';

PlatformIoBridge createBridge() => _StubPlatformBridge();

class _StubPlatformBridge extends PlatformIoBridge {
  @override
  HostOs get currentHostOs => HostOs.other;

  @override
  Future<JvmEngineProcess?> startJvmEngine() async => null;

  @override
  Future<bool> openExternalUrl(String url) async => false;
}
