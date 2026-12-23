import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_class/services/platform_io_bridge_io.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeIOSink implements IOSink {
  final List<String> lines = <String>[];

  @override
  Encoding encoding = utf8;

  @override
  void writeln([Object? object = '']) {
    lines.add(object.toString());
  }

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {}

  @override
  Future<void> get done => Future<void>.value();

  @override
  void add(List<int> data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  void write(Object? object) {}

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) {}

  @override
  void writeCharCode(int charCode) {}
}

class _FakeJvmProcess implements Process {
  _FakeJvmProcess(this.pid);

  @override
  final int pid;

  final StreamController<List<int>> stdoutController =
      StreamController<List<int>>();
  final _FakeIOSink fakeStdin = _FakeIOSink();
  bool killed = false;

  void emitLine(String line) {
    stdoutController.add(utf8.encode('$line\n'));
  }

  @override
  Future<int> get exitCode => Completer<int>().future;

  @override
  Stream<List<int>> get stdout => stdoutController.stream;

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();

  @override
  IOSink get stdin => fakeStdin;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    return true;
  }
}

void main() {
  group('platform_io_bridge_io JVM & external URL hardening', () {
    tearDown(resetIoPlatformBridgeForTest);

    test('sendLine removes timed-out completer so next reply stays in sync', () async {
      final proc = _FakeJvmProcess(1001);
      final handle = createJvmEngineProcessForTest(
        proc,
        rpcTimeout: const Duration(milliseconds: 30),
      );

      // First request times out with no reply emitted.
      await expectLater(
        handle.sendLine('{"id":1}'),
        throwsA(isA<TimeoutException>()),
      );

      // Second request receives its own reply without desync.
      final secondFuture = handle.sendLine('{"id":2}');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      proc.emitLine('{"id":2,"ok":true}');

      expect(await secondFuture, '{"id":2,"ok":true}');
      await handle.dispose();
      await proc.stdoutController.close();
    });

    test('dispose kills process, fails pending sendLine, and rejects further calls', () async {
      final proc = _FakeJvmProcess(1002);
      final handle = createJvmEngineProcessForTest(
        proc,
        rpcTimeout: const Duration(seconds: 5),
      );

      final pending = handle.sendLine('{"id":1}');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await handle.dispose();

      expect(proc.killed, isTrue);
      await expectLater(pending, throwsA(isA<StateError>()));
      await expectLater(
        handle.sendLine('{"id":2}'),
        throwsA(isA<StateError>()),
      );
      await proc.stdoutController.close();
    });

    test('startJvmEngine disposes spawned process when ping throws or returns invalid JSON', () async {
      final proc = _FakeJvmProcess(1003);
      configureIoPlatformBridgeForTest(
        engineJarPathOverride: '/fake/launcher3-engine.jar',
        jvmRpcTimeout: const Duration(milliseconds: 30),
        jvmProcessStarterOverride: (_, _) async => proc,
      );

      final bridge = createBridge();
      final result = await bridge.startJvmEngine();

      expect(result, isNull);
      expect(proc.killed, isTrue);
      await proc.stdoutController.close();
    });

    test('openExternalUrl returns false cleanly when OS opener times out', () async {
      configureIoPlatformBridgeForTest(
        externalUrlTimeout: const Duration(milliseconds: 30),
        externalUrlRunnerOverride: (_, _) => Completer<ProcessResult>().future,
      );

      final bridge = createBridge();
      final opened = await bridge.openExternalUrl('https://example.com');
      expect(opened, isFalse);
    });
  });
}
