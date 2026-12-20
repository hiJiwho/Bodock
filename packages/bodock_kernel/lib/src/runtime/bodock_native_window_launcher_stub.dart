import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Result of attempting to spawn a native OS module sub-window process.
class BodockNativeWindowLaunchResult {
  const BodockNativeWindowLaunchResult({
    required this.launched,
    this.pid,
    this.error,
    this.args = const <String>[],
    this.focusedExisting = false,
  });

  final bool launched;
  final int? pid;
  final String? error;
  final List<String> args;
  final bool focusedExisting;
}

/// Web/non-IO stub for native OS module sub-window launcher.
class BodockNativeWindowLauncher {
  BodockNativeWindowLauncher._();

  static final ValueNotifier<Set<String>> openModuleIds =
      ValueNotifier<Set<String>>(<String>{});

  @visibleForTesting
  static dynamic processStarterOverride;

  @visibleForTesting
  static Future<bool> Function(int pid)? isProcessAliveOverride;

  @visibleForTesting
  static Future<bool> Function(int pid)? focusProcessWindowOverride;

  @visibleForTesting
  static String? executablePathOverride;

  @visibleForTesting
  static VoidCallback? exitOverride;

  @visibleForTesting
  static Future<void> Function()? restoreHomeFocusOverride;

  static Future<BodockNativeWindowLaunchResult> launch({
    required String moduleId,
    String? role,
    bool bare = true,
    String? title,
    String? url,
  }) async {
    return const BodockNativeWindowLaunchResult(
      launched: false,
      error: 'Native OS module sub-window is not supported on Web.',
    );
  }

  @visibleForTesting
  static Future<void> pollActiveProcesses() async {}

  static Future<void> setNativeWindowTitle(String title) async {}

  static Future<void> setNativeWindowSize({
    required double width,
    required double height,
  }) async {}

  static Future<Size?> getNativeWindowSize() async => null;

  static Future<bool> toggleNativeWindowMaximize() async => false;

  static Future<bool> isNativeWindowMaximized() async => false;

  static Future<void> startNativeWindowDrag() async {}

  static Future<bool> closeNativeWindow() async => false;

  static Future<void> closeCurrentNativeWindow() async {}

  static Future<bool> focusProcessWindow(int pid) async => false;

  static Future<void> restoreHomeFocus() async {}

  static void disposeForTest() {}
}
