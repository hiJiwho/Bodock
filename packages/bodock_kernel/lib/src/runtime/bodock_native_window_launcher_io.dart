import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../evc/bodock_bdm_spec.dart';
import 'bodock_sub_window_args.dart';

/// Result of attempting to spawn a native OS module sub-window process.
class BodockNativeWindowLaunchResult {
  const BodockNativeWindowLaunchResult({
    required this.launched,
    this.pid,
    this.error,
    this.args = const <String>[],
  });

  final bool launched;
  final int? pid;
  final String? error;
  final List<String> args;
}

typedef BodockProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  ProcessStartMode mode,
});

/// Spawns and tracks real OS module sub-windows via `Process.start` (detached)
/// using `Platform.resolvedExecutable` with `--module=<id> [--role=<role>] --bare=1`.
class BodockNativeWindowLauncher {
  BodockNativeWindowLauncher._();

  static const MethodChannel _windowChannel =
      MethodChannel('com.bodock/window_overlay');

  /// Reactive set of canonical module IDs currently open in native OS sub-windows.
  static final ValueNotifier<Set<String>> openModuleIds =
      ValueNotifier<Set<String>>(<String>{});

  static final Map<String, Set<int>> _pidsByModule = <String, Set<int>>{};
  static Timer? _pollTimer;

  /// Optional test hook overriding `Process.start`.
  @visibleForTesting
  static BodockProcessStarter? processStarterOverride;

  /// Optional test hook overriding liveness checks for detached PIDs.
  @visibleForTesting
  static Future<bool> Function(int pid)? isProcessAliveOverride;

  /// Optional test hook overriding `Platform.resolvedExecutable`.
  @visibleForTesting
  static String? executablePathOverride;

  /// Optional test hook overriding `exit(0)` when closing the current sub-window.
  @visibleForTesting
  static VoidCallback? exitOverride;

  /// Optional test hook overriding native home-window focus restoration.
  @visibleForTesting
  static Future<void> Function()? restoreHomeFocusOverride;

  /// Launches a standalone OS sub-window process for [moduleId].
  static Future<BodockNativeWindowLaunchResult> launch({
    required String moduleId,
    String? role,
    bool bare = true,
    String? title,
    String? url,
  }) async {
    final canonicalId = BodockModuleIds.canonicalize(moduleId.trim());
    final cliArgs = BodockSubWindowArgs(
      moduleId: canonicalId,
      role: role,
      bare: bare,
      title: title,
      url: url,
    ).toCliArgs();

    final executable = executablePathOverride ?? Platform.resolvedExecutable;
    if (executable.isEmpty) {
      debugPrint(
        '[BodockNativeWindowLauncher] Failed to launch "$canonicalId": '
        'Platform.resolvedExecutable is empty',
      );
      return BodockNativeWindowLaunchResult(
        launched: false,
        error: 'Platform.resolvedExecutable is empty',
        args: cliArgs,
      );
    }

    try {
      final starter = processStarterOverride ?? _defaultStartProcess;
      final process = await starter(
        executable,
        cliArgs,
        mode: ProcessStartMode.detached,
      );
      final pid = process.pid;
      _trackPid(canonicalId, pid);

      // Guard exitCode access: detached processes on dart:io may throw
      // StateError when accessing exitCode, in which case the 2-second poll
      // cleans up exited sub-windows instead.
      try {
        unawaited(
          process.exitCode.then((_) => _untrackPid(canonicalId, pid)).catchError(
            (_) {},
          ),
        );
      } catch (_) {}

      debugPrint(
        '[BodockNativeWindowLauncher] Launched native sub-window for '
        '"$canonicalId" (pid=$pid, args=$cliArgs)',
      );
      return BodockNativeWindowLaunchResult(
        launched: true,
        pid: pid,
        args: cliArgs,
      );
    } catch (e) {
      debugPrint(
        '[BodockNativeWindowLauncher] Failed to launch native sub-window for '
        '"$canonicalId" (args=$cliArgs): $e',
      );
      return BodockNativeWindowLaunchResult(
        launched: false,
        error: e.toString(),
        args: cliArgs,
      );
    }
  }

  static Future<Process> _defaultStartProcess(
    String executable,
    List<String> arguments, {
    ProcessStartMode mode = ProcessStartMode.detached,
  }) {
    return Process.start(executable, arguments, mode: mode);
  }

  static void _trackPid(String canonicalId, int pid) {
    final set = _pidsByModule.putIfAbsent(canonicalId, () => <int>{});
    set.add(pid);
    _publishOpenModules();
    _ensurePollTimer();
  }

  static void _untrackPid(String canonicalId, int pid) {
    final set = _pidsByModule[canonicalId];
    if (set == null) return;
    set.remove(pid);
    if (set.isEmpty) {
      _pidsByModule.remove(canonicalId);
    }
    _publishOpenModules();
    if (_pidsByModule.isEmpty) {
      _pollTimer?.cancel();
      _pollTimer = null;
      unawaited(restoreHomeFocus());
    }
  }

  static void _publishOpenModules() {
    openModuleIds.value = Set<String>.unmodifiable(_pidsByModule.keys);
  }

  static void _ensurePollTimer() {
    if (_pollTimer != null) return;
    _pollTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(pollActiveProcesses()),
    );
  }

  /// Checks all tracked detached sub-window PIDs and removes any that have exited.
  @visibleForTesting
  static Future<void> pollActiveProcesses() async {
    if (_pidsByModule.isEmpty) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }

    final snapshot = <MapEntry<String, int>>[];
    for (final entry in _pidsByModule.entries) {
      for (final pid in entry.value) {
        snapshot.add(MapEntry<String, int>(entry.key, pid));
      }
    }

    for (final pair in snapshot) {
      final alive = await _isPidAlive(pair.value);
      if (!alive) {
        _untrackPid(pair.key, pair.value);
      }
    }
  }

  static Future<bool> _isPidAlive(int pid) async {
    if (pid <= 0) return false;
    final override = isProcessAliveOverride;
    if (override != null) {
      return override(pid);
    }
    if (Platform.isWindows) {
      try {
        final alive = await _windowChannel.invokeMethod<bool>(
          'isProcessAlive',
          pid,
        );
        if (alive != null) return alive;
      } catch (_) {}
      return true;
    }
    // POSIX (macOS/Linux): sending signal 0 is not exposed in dart:io,
    // so check /proc/<pid> on Linux or keep alive if unknown.
    if (Platform.isLinux) {
      return Directory('/proc/$pid').existsSync();
    }
    return true;
  }

  /// Updates the OS title bar text for the current native sub-window.
  static Future<void> setNativeWindowTitle(String title) async {
    if (!Platform.isWindows) return;
    try {
      await _windowChannel.invokeMethod<void>('setWindowTitle', title);
    } catch (_) {}
  }

  /// Resizes the current native sub-window (clamped in runner to min 960×640, max 90% screen).
  static Future<void> setNativeWindowSize({
    required double width,
    required double height,
  }) async {
    if (!Platform.isWindows) return;
    try {
      await _windowChannel.invokeMethod<void>(
        'setWindowSize',
        <String, double>{'width': width, 'height': height},
      );
    } catch (_) {}
  }

  /// Reads the current native OS window size in logical pixels, if supported.
  static Future<Size?> getNativeWindowSize() async {
    if (!Platform.isWindows) return null;
    try {
      final raw = await _windowChannel.invokeMethod<Map<Object?, Object?>>(
        'getWindowSize',
      );
      if (raw == null) return null;
      final w = (raw['width'] as num?)?.toDouble();
      final h = (raw['height'] as num?)?.toDouble();
      if (w == null || h == null || w <= 0 || h <= 0) return null;
      return Size(w, h);
    } catch (_) {
      return null;
    }
  }

  /// Toggles maximize/restore state on the current Windows native window.
  /// Returns the new maximized state (`true` if maximized).
  static Future<bool> toggleNativeWindowMaximize() async {
    if (!Platform.isWindows) return false;
    try {
      final result = await _windowChannel.invokeMethod<bool>('toggleMaximize');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Queries whether the current Windows native window is maximized.
  static Future<bool> isNativeWindowMaximized() async {
    if (!Platform.isWindows) return false;
    try {
      final result = await _windowChannel.invokeMethod<bool>('isMaximized');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Begins native OS drag move for a borderless Windows sub-window.
  static Future<void> startNativeWindowDrag() async {
    if (!Platform.isWindows) return;
    try {
      await _windowChannel.invokeMethod<bool>('startDrag');
    } catch (_) {}
  }

  /// Closes the current native OS window via the `closeWindow` channel method.
  static Future<bool> closeNativeWindow() async {
    if (Platform.isWindows) {
      try {
        final result = await _windowChannel.invokeMethod<bool>('closeWindow');
        return result ?? true;
      } catch (_) {}
    }
    final customExit = exitOverride;
    if (customExit != null) {
      customExit();
      return true;
    }
    exit(0);
  }

  /// Closes the current native OS sub-window process cleanly.
  static Future<void> closeCurrentNativeWindow() async {
    await closeNativeWindow();
  }

  /// Restores Win32 focus, activation, and pointer input on the home window
  /// after a native OS module sub-window closes.
  static Future<void> restoreHomeFocus() async {
    final override = restoreHomeFocusOverride;
    if (override != null) {
      await override();
      return;
    }
    if (!Platform.isWindows) return;
    try {
      await _windowChannel.invokeMethod<void>('restoreHomeFocus');
    } catch (_) {}
  }

  /// Resets internal state and test hooks.
  @visibleForTesting
  static void disposeForTest() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _pidsByModule.clear();
    openModuleIds.value = const <String>{};
    processStarterOverride = null;
    isProcessAliveOverride = null;
    executablePathOverride = null;
    exitOverride = null;
    restoreHomeFocusOverride = null;
  }
}
