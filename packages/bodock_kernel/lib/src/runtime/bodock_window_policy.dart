import 'package:flutter/foundation.dart';

import 'bodock_web_platform_stub.dart'
    if (dart.library.html) 'bodock_web_platform_web.dart';

/// Platform-aware default presentation policy for launching Bo-dock modules.
enum BodockWindowMode {
  /// Separate native OS sub-window via `Process.start` (detached), falling back
  /// to a centered in-app window on failure (Windows/macOS/Linux desktop).
  desktopWindow,

  /// Separate browser popup window launched synchronously via `about:blank`
  /// (desktop Web browsers).
  webPopupWindow,

  /// Full-screen route with persistent host chrome (Android/iOS and mobile Web).
  fullscreen,
}

/// Resolves the default [BodockWindowMode] for the current runtime platform.
BodockWindowMode resolveBodockWindowMode() {
  if (kIsWeb) {
    return bodockWebIsMobileBrowser()
        ? BodockWindowMode.fullscreen
        : BodockWindowMode.webPopupWindow;
  }
  switch (defaultTargetPlatform) {
    case TargetPlatform.windows:
    case TargetPlatform.macOS:
    case TargetPlatform.linux:
      return BodockWindowMode.desktopWindow;
    case TargetPlatform.android:
    case TargetPlatform.iOS:
    case TargetPlatform.fuchsia:
      return BodockWindowMode.fullscreen;
  }
}
