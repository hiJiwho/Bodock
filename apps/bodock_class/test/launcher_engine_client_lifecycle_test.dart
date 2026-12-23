import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/services/platform_io_types.dart';

class _FakeJvmEngineProcess implements JvmEngineProcess {
  _FakeJvmEngineProcess({this.onSendLine});

  final Future<String> Function(String requestJson)? onSendLine;
  int disposeCount = 0;

  @override
  Future<String> sendLine(String requestJson) {
    if (onSendLine != null) {
      return onSendLine!(requestJson);
    }
    return Future<String>.value(jsonEncode({
      'ok': true,
      'countX': 15,
      'countY': 9,
      'cellWidth': 64,
      'cellHeight': 64,
      'hasVerticalHotseat': false,
      'hotseatCount': 6,
      'screenOrder': [0],
      'items': <Object?>[],
      'hotseatItems': <Object?>[],
    }));
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

class _FakeDesktopBridge extends PlatformIoBridge {
  _FakeDesktopBridge(this._onStartJvm);

  final Future<JvmEngineProcess?> Function() _onStartJvm;
  int startCalls = 0;

  @override
  HostOs get currentHostOs => HostOs.windows;

  @override
  Future<JvmEngineProcess?> startJvmEngine() {
    startCalls++;
    return _onStartJvm();
  }

  @override
  Future<bool> openExternalUrl(String url) async => false;
}

void main() {
  test('concurrent connect() calls are single-flight and spawn only one JVM process', () async {
    final gate = Completer<JvmEngineProcess?>();
    final fakeProc = _FakeJvmEngineProcess();
    final bridge = _FakeDesktopBridge(() => gate.future);

    final client = LauncherEngineClient(
      ioBridge: bridge,
      enableProcessSpawn: true,
      seedDefaultSystemApps: false,
    );

    final f1 = client.connect();
    final f2 = client.connect();
    expect(bridge.startCalls, 1);

    gate.complete(fakeProc);
    final results = await Future.wait([f1, f2]);
    expect(results[0].backend, EngineBackend.jvmStdio);
    expect(results[1].backend, EngineBackend.jvmStdio);
    expect(bridge.startCalls, 1);

    await client.dispose();
    expect(fakeProc.disposeCount, 1);
    expect(client.backend, EngineBackend.standaloneFallback);
  });

  test('dispose() during in-flight connect() disposes late JVM process instead of leaking it', () async {
    final gate = Completer<JvmEngineProcess?>();
    final fakeProc = _FakeJvmEngineProcess();
    final bridge = _FakeDesktopBridge(() => gate.future);

    final client = LauncherEngineClient(
      ioBridge: bridge,
      enableProcessSpawn: true,
      seedDefaultSystemApps: false,
    );

    final connectFuture = client.connect();
    await client.dispose();

    gate.complete(fakeProc);
    final state = await connectFuture;
    expect(state.backend, EngineBackend.standaloneFallback);
    expect(fakeProc.disposeCount, 1);
    expect(client.backend, EngineBackend.standaloneFallback);
  });

  test('hung JVM RPC times out and falls back cleanly instead of hanging UI', () async {
    final neverCompletes = Completer<String>();
    final fakeProc = _FakeJvmEngineProcess(
      onSendLine: (_) => neverCompletes.future,
    );
    final bridge = _FakeDesktopBridge(() async => fakeProc);

    final client = LauncherEngineClient(
      ioBridge: bridge,
      enableProcessSpawn: true,
      seedDefaultSystemApps: false,
      rpcTimeout: const Duration(milliseconds: 60),
    );

    final state = await client.connect();
    expect(state.backend, EngineBackend.jvmStdio);
    expect(state.countX, 15);
    expect(state.countY, 9);

    await client.dispose();
    expect(fakeProc.disposeCount, 1);
  });
}
