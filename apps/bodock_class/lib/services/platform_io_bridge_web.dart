import 'dart:js_interop';

import 'platform_io_types.dart';

@JS('window.open')
external JSAny? _windowOpen(String url, String target, String features);

PlatformIoBridge createBridge() => _WebPlatformBridge();

class _WebPlatformBridge extends PlatformIoBridge {
  @override
  HostOs get currentHostOs => HostOs.web;

  @override
  Future<JvmEngineProcess?> startJvmEngine() async => null;

  @override
  Future<bool> openExternalUrl(String url) async {
    try {
      _windowOpen(url, '_blank', 'noopener,noreferrer');
      return true;
    } catch (_) {
      return false;
    }
  }
}
