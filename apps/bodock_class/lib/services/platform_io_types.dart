/// Host operating system category exposed without importing `dart:io`.
enum HostOs {
  android,
  macos,
  windows,
  linux,
  web,
  other,
}

/// Handle to a running desktop JVM JSON-RPC engine subprocess (`launcher3-engine.jar`).
abstract class JvmEngineProcess {
  Future<String> sendLine(String requestJson);
  Future<void> dispose();
}

/// Platform-specific I/O bridge selected via conditional imports so Flutter Web
/// builds cleanly with zero `dart:io` imports.
abstract class PlatformIoBridge {
  HostOs get currentHostOs;

  bool get isAndroid => currentHostOs == HostOs.android;

  bool get isDesktop =>
      currentHostOs == HostOs.macos ||
      currentHostOs == HostOs.windows ||
      currentHostOs == HostOs.linux;

  bool get isWeb => currentHostOs == HostOs.web;

  /// Attempts to spawn the desktop JVM `launcher3-engine.jar` subprocess.
  /// Returns `null` on Web/Android or when Java / JAR is unavailable.
  Future<JvmEngineProcess?> startJvmEngine();

  /// Opens an external HTTP/HTTPS URL on desktop shells or Web browser tabs.
  Future<bool> openExternalUrl(String url);
}
