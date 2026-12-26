import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../evc/bodock_bdm_spec.dart';
import '../ui/bodock_tbp_close_diag_stub.dart'
    if (dart.library.io) '../ui/bodock_tbp_close_diag_io.dart';
import 'bodock_sub_window_args.dart';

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

  /// True when an already-running OS sub-window for the same module was
  /// brought to the foreground instead of spawning a duplicate process.
  final bool focusedExisting;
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
  static final Map<String, int> _pidBySingletonKey = <String, int>{};
  static final Map<String, Future<BodockNativeWindowLaunchResult>>
      _inFlightLaunches =
      <String, Future<BodockNativeWindowLaunchResult>>{};
  static Timer? _pollTimer;
  static bool _pollingInFlight = false;

  /// Timeout applied to `isProcessAlive` liveness checks during polling.
  @visibleForTesting
  static Duration isProcessAliveTimeout = const Duration(seconds: 2);

  /// Optional test hook overriding `Process.start`.
  @visibleForTesting
  static BodockProcessStarter? processStarterOverride;

  /// Optional test hook overriding liveness checks for detached PIDs.
  @visibleForTesting
  static Future<bool> Function(int pid)? isProcessAliveOverride;

  /// Optional test hook overriding focusing an existing OS sub-window by PID.
  @visibleForTesting
  static Future<bool> Function(int pid)? focusProcessWindowOverride;

  /// Optional test hook overriding `Platform.resolvedExecutable`.
  @visibleForTesting
  static String? executablePathOverride;

  /// Optional test hook overriding `exit(0)` when closing the current sub-window.
  @visibleForTesting
  static VoidCallback? exitOverride;

  /// Optional test hook overriding native home-window focus restoration.
  @visibleForTesting
  static Future<void> Function()? restoreHomeFocusOverride;

  static String _singletonKeyFor(String canonicalId, String? url) {
    final trimmedUrl = url?.trim() ?? '';
    if ((canonicalId == 'second-layer' || canonicalId == 'webview') &&
        trimmedUrl.isNotEmpty) {
      return '$canonicalId::$trimmedUrl';
    }
    return canonicalId;
  }

  /// Launches a standalone OS sub-window process for [moduleId], enforcing
  /// singleton-per-module behavior: if a live window is already open (or
  /// currently launching) for the same module, focuses it instead of spawning
  /// a duplicate OS window.
  static Future<BodockNativeWindowLaunchResult> launch({
    required String moduleId,
    String? role,
    bool bare = true,
    String? title,
    String? url,
  }) {
    final canonicalId = BodockModuleIds.canonicalize(moduleId.trim());
    // S3-02: Store must always open as an in-app modal dialog, never as a
    // detached OS sub-window process (which creates a stray taskbar icon and
    // has no standalone Store renderer).
    if (canonicalId == 'store' || canonicalId == 'sys-store') {
      return Future<BodockNativeWindowLaunchResult>.value(
        const BodockNativeWindowLaunchResult(
          launched: false,
          error: 'Store must open as an in-app modal dialog',
        ),
      );
    }
    final singletonKey = _singletonKeyFor(canonicalId, url);
    final inFlight = _inFlightLaunches[singletonKey];
    if (inFlight != null) {
      return inFlight;
    }

    final future = _launchLocked(
      canonicalId: canonicalId,
      singletonKey: singletonKey,
      role: role,
      bare: bare,
      title: title,
      url: url,
    );
    _inFlightLaunches[singletonKey] = future;
    future.whenComplete(() {
      if (identical(_inFlightLaunches[singletonKey], future)) {
        _inFlightLaunches.remove(singletonKey);
      }
    });
    return future;
  }

  static Future<BodockNativeWindowLaunchResult> _launchLocked({
    required String canonicalId,
    required String singletonKey,
    String? role,
    bool bare = true,
    String? title,
    String? url,
  }) async {
    final cliArgs = BodockSubWindowArgs(
      moduleId: canonicalId,
      role: role,
      bare: bare,
      title: title,
      url: url,
    ).toCliArgs();

    // Singleton guard: if an existing OS sub-window for this module is still
    // alive, bring it to the foreground instead of spawning a second window.
    final existingPid = _pidBySingletonKey[singletonKey];
    if (existingPid != null) {
      final alive = await _isPidAlive(existingPid);
      if (alive) {
        await focusProcessWindow(existingPid);
        debugPrint(
          '[BodockNativeWindowLauncher] Reusing existing sub-window for '
          '"$canonicalId" (pid=$existingPid)',
        );
        return BodockNativeWindowLaunchResult(
          launched: true,
          pid: existingPid,
          args: cliArgs,
          focusedExisting: true,
        );
      }
      _untrackPid(canonicalId, existingPid);
    }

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
      _trackPid(canonicalId, pid, singletonKey: singletonKey);

      // Guard exitCode access: detached processes on dart:io may throw
      // StateError when accessing exitCode, in which case the 500ms poll
      // cleans up exited sub-windows instead.
      try {
        unawaited(
          process.exitCode.then((_) => _untrackPid(canonicalId, pid)).catchError(
            (_) {},
          ),
        );
      } catch (e) {
        debugPrint('[BodockNativeWindowLauncher] exitCode watch unavailable for pid=$pid: $e');
      }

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

  static void _trackPid(
    String canonicalId,
    int pid, {
    String? singletonKey,
  }) {
    final set = _pidsByModule.putIfAbsent(canonicalId, () => <int>{});
    set.add(pid);
    _pidBySingletonKey[singletonKey ?? canonicalId] = pid;
    _publishOpenModules();
    _ensurePollTimer();
  }

  static void _untrackPid(String canonicalId, int pid) {
    _pidBySingletonKey.removeWhere((_, trackedPid) => trackedPid == pid);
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
    if (_pollingInFlight) return;
    if (_pidsByModule.isEmpty) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }

    _pollingInFlight = true;
    try {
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
    } finally {
      _pollingInFlight = false;
    }
  }

  static Future<bool> _isPidAlive(int pid) async {
    if (pid <= 0) return false;
    final override = isProcessAliveOverride;
    if (override != null) {
      try {
        return await override(pid).timeout(isProcessAliveTimeout);
      } catch (_) {
        return true;
      }
    }
    if (Platform.isWindows) {
      try {
        final alive = await _windowChannel
            .invokeMethod<bool>('isProcessAlive', pid)
            .timeout(isProcessAliveTimeout);
        if (alive != null) return alive;
      } catch (e) {
        debugPrint('[BodockNativeWindowLauncher] isProcessAlive($pid) failed: $e');
      }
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
    } catch (e) {
      debugPrint('[BodockNativeWindowLauncher] setWindowTitle failed: $e');
    }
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
    } catch (e) {
      debugPrint('[BodockNativeWindowLauncher] setWindowSize failed: $e');
    }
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
    } catch (e) {
      debugPrint('[BodockNativeWindowLauncher] startDrag failed: $e');
    }
  }

  /// Closes the current native OS window via the `closeWindow` channel method.
  static Future<bool> closeNativeWindow() async {
    BodockTbpCloseDiag.log(
      'NativeWindowLauncher.closeNativeWindow',
      'isWindows=${Platform.isWindows} hasExitOverride=${exitOverride != null}',
    );
    if (Platform.isWindows) {
      try {
        final result = await _windowChannel.invokeMethod<bool>('closeWindow');
        return result ?? true;
      } catch (e) {
        debugPrint('[BodockNativeWindowLauncher] closeWindow failed: $e');
      }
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
  /// Brings an already-running native OS sub-window owned by [pid] to the
  /// foreground (restoring it if minimized).
  static Future<bool> focusProcessWindow(int pid) async {
    if (pid <= 0) return false;
    final override = focusProcessWindowOverride;
    if (override != null) {
      return override(pid);
    }
    if (!Platform.isWindows) return false;
    try {
      final result = await _windowChannel.invokeMethod<bool>(
        'focusProcessWindow',
        pid,
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> restoreHomeFocus() async {
    final override = restoreHomeFocusOverride;
    if (override != null) {
      await override();
      return;
    }
    if (!Platform.isWindows) return;
    try {
      await _windowChannel.invokeMethod<void>('restoreHomeFocus');
    } catch (e) {
      debugPrint('[BodockNativeWindowLauncher] restoreHomeFocus failed: $e');
    }
  }

  /// Resets internal state and test hooks.
  @visibleForTesting
  static void disposeForTest() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _pollingInFlight = false;
    isProcessAliveTimeout = const Duration(seconds: 2);
    _pidsByModule.clear();
    _pidBySingletonKey.clear();
    _inFlightLaunches.clear();
    openModuleIds.value = const <String>{};
    processStarterOverride = null;
    isProcessAliveOverride = null;
    focusProcessWindowOverride = null;
    executablePathOverride = null;
    exitOverride = null;
    restoreHomeFocusOverride = null;
  }

  /// Alias for [disposeForTest].
  @visibleForTesting
  static void resetForTest() => disposeForTest();
}
