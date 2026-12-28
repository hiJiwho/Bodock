import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform, Process, ProcessResult;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, visibleForTesting;

import 'platform_io_types.dart';

PlatformIoBridge createBridge() => _IoPlatformBridge();

class _IoJvmEngineProcess implements JvmEngineProcess {
  _IoJvmEngineProcess(
    this._process, {
    Duration rpcTimeout = const Duration(seconds: 5),
  }) : _rpcTimeout = rpcTimeout {
    _stdoutSub = _process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
      (line) {
        if (_pendingReplies.isNotEmpty) {
          final pending = _pendingReplies.removeFirst();
          if (!pending.isCompleted) {
            pending.complete(line);
          }
        }
      },
      onError: (Object error, StackTrace _) {
        _failPendingReplies(error);
      },
      onDone: () {
        _failPendingReplies(StateError('JVM engine terminated'));
      },
    );
    _stderrSub = _process.stderr.listen((_) {}, onError: (_) {});
  }

  final Process _process;
  final Duration _rpcTimeout;
  StreamSubscription<List<int>>? _stderrSub;
  StreamSubscription<String>? _stdoutSub;
  final Queue<Completer<String>> _pendingReplies = Queue<Completer<String>>();
  Future<void> _rpcMutex = Future<void>.value();
  bool _disposed = false;

  void _failPendingReplies(Object error) {
    while (_pendingReplies.isNotEmpty) {
      final pending = _pendingReplies.removeFirst();
      if (!pending.isCompleted) {
        pending.completeError(error);
      }
    }
  }

  @override
  Future<String> sendLine(String requestJson) {
    if (_disposed) {
      return Future<String>.error(StateError('JVM engine disposed'));
    }
    final next = _rpcMutex.then((_) async {
      if (_disposed) {
        throw StateError('JVM engine disposed');
      }
      final completer = Completer<String>();
      _pendingReplies.addLast(completer);
      try {
        _process.stdin.writeln(requestJson);
        await _process.stdin.flush();
        return await completer.future.timeout(_rpcTimeout);
      } catch (_) {
        _pendingReplies.remove(completer);
        rethrow;
      }
    });
    _rpcMutex = next.then((_) {}, onError: (_) {});
    return next;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await _stdoutSub?.cancel();
    _stdoutSub = null;
    await _stderrSub?.cancel();
    _stderrSub = null;
    _failPendingReplies(StateError('JVM engine disposed'));
    try {
      await _process.stdin.close();
    } catch (e) {
      debugPrint('[Class] JVM stdin close failed during dispose: ${BodockErrorSanitizer.sanitize(e)}');
    }
    _process.kill();
  }
}

/// Creates a [_IoJvmEngineProcess] backed by [process] for unit testing.
@visibleForTesting
JvmEngineProcess createJvmEngineProcessForTest(
  Process process, {
  Duration rpcTimeout = const Duration(seconds: 5),
}) =>
    _IoJvmEngineProcess(process, rpcTimeout: rpcTimeout);

class _IoPlatformBridge extends PlatformIoBridge {
  @visibleForTesting
  static Duration externalUrlTimeout = const Duration(seconds: 10);

  @visibleForTesting
  static Future<ProcessResult> Function(
    String executable,
    List<String> arguments,
  )? externalUrlRunnerOverride;

  @visibleForTesting
  static Future<Process> Function(
    String executable,
    List<String> arguments,
  )? jvmProcessStarterOverride;

  @visibleForTesting
  static String? engineJarPathOverride;

  @visibleForTesting
  static Duration jvmRpcTimeout = const Duration(seconds: 5);

  @visibleForTesting
  static void resetForTest() {
    externalUrlTimeout = const Duration(seconds: 10);
    externalUrlRunnerOverride = null;
    jvmProcessStarterOverride = null;
    engineJarPathOverride = null;
    jvmRpcTimeout = const Duration(seconds: 5);
  }

  @override
  HostOs get currentHostOs {
    if (Platform.isAndroid) return HostOs.android;
    if (Platform.isMacOS) return HostOs.macos;
    if (Platform.isWindows) return HostOs.windows;
    if (Platform.isLinux) return HostOs.linux;
    return HostOs.other;
  }

  @override
  Future<JvmEngineProcess?> startJvmEngine() async {
    if (!isDesktop) {
      return null;
    }
    final jarPath = engineJarPathOverride ?? _locateEngineJar();
    if (jarPath == null) {
      return null;
    }
    _IoJvmEngineProcess? handle;
    try {
      final starter = jvmProcessStarterOverride ?? Process.start;
      final process = await starter('java', ['-jar', jarPath, '--stdio']);
      handle = _IoJvmEngineProcess(process, rpcTimeout: jvmRpcTimeout);
      final ping = await handle.sendLine(jsonEncode({'method': 'ping'}));
      final parsed = jsonDecode(ping) as Map<String, dynamic>;
      if (parsed['ok'] == true) {
        return handle;
      }
      await handle.dispose();
      return null;
    } catch (_) {
      await handle?.dispose();
      return null;
    }
  }

  String? _locateEngineJar() {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final candidates = <String>[
      '${exeDir.path}/launcher3-engine.jar',
      '${exeDir.path}/data/launcher3-engine.jar',
      '${exeDir.parent.path}/Resources/launcher3-engine.jar',
      if (kDebugMode) ...[
        '${Directory.current.path}/engine/build/libs/launcher3-engine.jar',
        '${Directory.current.path}/../engine/build/libs/launcher3-engine.jar',
      ],
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        return path;
      }
    }
    return null;
  }

  static bool _isSafeExternalUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('-') ||
        RegExp(r'[\x00-\x1F\x7F\s"`<>]').hasMatch(trimmed)) {
      return false;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'http' || scheme == 'https') {
      return uri.host.trim().isNotEmpty && uri.userInfo.isEmpty;
    }
    if (scheme == 'mailto') {
      return uri.path.trim().isNotEmpty;
    }
    if (scheme == 'bodock' || scheme == 'boardest') {
      return uri.host.trim().isNotEmpty || uri.path.trim().isNotEmpty;
    }
    return false;
  }

  @override
  Future<bool> openExternalUrl(String url) async {
    final trimmed = url.trim();
    if (!_isSafeExternalUrl(trimmed)) return false;
    final runner = externalUrlRunnerOverride ?? Process.run;
    try {
      if (Platform.isMacOS) {
        final result =
            await runner('open', ['--', trimmed]).timeout(externalUrlTimeout);
        return result.exitCode == 0;
      }
      if (Platform.isWindows) {
        if (externalUrlRunnerOverride == null) {
          final launchRes = await BodockExternalBrowserLauncher.launchUrl(trimmed);
          return launchRes.launched;
        }
        final candidates = BodockExternalBrowserLauncher.resolveWindowsLaunchCandidates(
          trimmed,
          fileExists: (p) => File(p).existsSync(),
          environment: Platform.environment,
        );
        for (final candidate in candidates) {
          final result = await runner(
            candidate.executable,
            candidate.arguments,
          ).timeout(externalUrlTimeout);
          if (result.exitCode == 0) return true;
        }
        return false;
      }
      if (Platform.isLinux) {
        final result =
            await runner('xdg-open', [trimmed]).timeout(externalUrlTimeout);
        return result.exitCode == 0;
      }
    } catch (_) {
      return false;
    }
    return false;
  }
}

/// Resets test hooks on [_IoPlatformBridge].
@visibleForTesting
void resetIoPlatformBridgeForTest() => _IoPlatformBridge.resetForTest();

/// Configures test overrides on [_IoPlatformBridge].
@visibleForTesting
void configureIoPlatformBridgeForTest({
  Duration? externalUrlTimeout,
  Future<ProcessResult> Function(String executable, List<String> arguments)?
      externalUrlRunnerOverride,
  Future<Process> Function(String executable, List<String> arguments)?
      jvmProcessStarterOverride,
  String? engineJarPathOverride,
  Duration? jvmRpcTimeout,
}) {
  if (externalUrlTimeout != null) {
    _IoPlatformBridge.externalUrlTimeout = externalUrlTimeout;
  }
  if (externalUrlRunnerOverride != null) {
    _IoPlatformBridge.externalUrlRunnerOverride = externalUrlRunnerOverride;
  }
  if (jvmProcessStarterOverride != null) {
    _IoPlatformBridge.jvmProcessStarterOverride = jvmProcessStarterOverride;
  }
  if (engineJarPathOverride != null) {
    _IoPlatformBridge.engineJarPathOverride = engineJarPathOverride;
  }
  if (jvmRpcTimeout != null) {
    _IoPlatformBridge.jvmRpcTimeout = jvmRpcTimeout;
  }
}
