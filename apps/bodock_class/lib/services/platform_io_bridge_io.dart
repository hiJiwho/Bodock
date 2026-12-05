import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform, Process;

import 'platform_io_types.dart';

PlatformIoBridge createBridge() => _IoPlatformBridge();

class _IoJvmEngineProcess implements JvmEngineProcess {
  _IoJvmEngineProcess(this._process) {
    _stdoutSub = _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
      (line) {
        if (_pendingReplies.isNotEmpty) {
          _pendingReplies.removeFirst().complete(line);
        }
      },
      onDone: () {
        while (_pendingReplies.isNotEmpty) {
          _pendingReplies
              .removeFirst()
              .completeError(StateError('JVM engine terminated'));
        }
      },
    );
  }

  final Process _process;
  StreamSubscription<String>? _stdoutSub;
  final Queue<Completer<String>> _pendingReplies = Queue<Completer<String>>();
  Future<void> _rpcMutex = Future<void>.value();

  @override
  Future<String> sendLine(String requestJson) {
    final next = _rpcMutex.then((_) async {
      final completer = Completer<String>();
      _pendingReplies.addLast(completer);
      _process.stdin.writeln(requestJson);
      await _process.stdin.flush();
      return completer.future.timeout(const Duration(seconds: 5));
    });
    _rpcMutex = next.then((_) {}, onError: (_) {});
    return next;
  }

  @override
  Future<void> dispose() async {
    await _stdoutSub?.cancel();
    _stdoutSub = null;
    _process.kill();
  }
}

class _IoPlatformBridge extends PlatformIoBridge {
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
    final jarPath = _locateEngineJar();
    if (jarPath == null) {
      return null;
    }
    try {
      final process = await Process.start('java', ['-jar', jarPath, '--stdio']);
      final handle = _IoJvmEngineProcess(process);
      final ping = await handle.sendLine(jsonEncode({'method': 'ping'}));
      final parsed = jsonDecode(ping) as Map<String, dynamic>;
      if (parsed['ok'] == true) {
        return handle;
      }
      await handle.dispose();
      return null;
    } catch (_) {
      return null;
    }
  }

  String? _locateEngineJar() {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final candidates = <String>[
      '${exeDir.path}/launcher3-engine.jar',
      '${exeDir.path}/data/launcher3-engine.jar',
      '${exeDir.parent.path}/Resources/launcher3-engine.jar',
      '${Directory.current.path}/engine/build/libs/launcher3-engine.jar',
      '${Directory.current.path}/../engine/build/libs/launcher3-engine.jar',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        return path;
      }
    }
    return null;
  }

  @override
  Future<bool> openExternalUrl(String url) async {
    try {
      if (Platform.isMacOS) {
        final result = await Process.run('open', [url]);
        return result.exitCode == 0;
      }
      if (Platform.isWindows) {
        final result = await Process.run('cmd', ['/c', 'start', '', url]);
        return result.exitCode == 0;
      }
      if (Platform.isLinux) {
        final result = await Process.run('xdg-open', [url]);
        return result.exitCode == 0;
      }
    } catch (_) {
      return false;
    }
    return false;
  }
}
