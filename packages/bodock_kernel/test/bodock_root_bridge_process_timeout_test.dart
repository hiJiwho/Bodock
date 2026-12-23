import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeProcess implements Process {
  _FakeProcess({
    this.pidValue = 4242,
    required Future<int> exitCodeFuture,
    List<int>? stdoutBytes,
    List<int>? stderrBytes,
  })  : _exitCodeFuture = exitCodeFuture,
        _stdoutController = StreamController<List<int>>(),
        _stderrController = StreamController<List<int>>() {
    if (stdoutBytes != null) {
      _stdoutController.add(stdoutBytes);
    }
    if (stderrBytes != null) {
      _stderrController.add(stderrBytes);
    }
  }

  final int pidValue;
  final Future<int> _exitCodeFuture;
  final StreamController<List<int>> _stdoutController;
  final StreamController<List<int>> _stderrController;

  bool killed = false;
  ProcessSignal? killedWith;

  void closeStreams() {
    if (!_stdoutController.isClosed) _stdoutController.close();
    if (!_stderrController.isClosed) _stderrController.close();
  }

  @override
  Future<int> get exitCode => _exitCodeFuture;

  @override
  int get pid => pidValue;

  @override
  Stream<List<int>> get stdout => _stdoutController.stream;

  @override
  Stream<List<int>> get stderr => _stderrController.stream;

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    killedWith = signal;
    closeStreams();
    return true;
  }
}

void main() {
  test('osLaunchProcess(detached: false) kills process with SIGKILL on timeout',
      () async {
    final bridge = BodockRootBridge();
    final exitCompleter = Completer<int>();
    final fake = _FakeProcess(exitCodeFuture: exitCompleter.future);

    bridge.processStarterOverride = (
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      ProcessStartMode mode = ProcessStartMode.normal,
    }) async {
      expect(mode, ProcessStartMode.normal);
      return fake;
    };

    final result = await bridge.osLaunchProcess(
      'hung-tool',
      arguments: const ['--wait'],
      detached: false,
      timeout: const Duration(milliseconds: 50),
    );

    expect(result['ok'], isFalse);
    expect(result['timedOut'], isTrue);
    expect(fake.killed, isTrue);
    expect(fake.killedWith, ProcessSignal.sigkill);
  });

  test('osLaunchProcess(detached: false) returns stdout, stderr, and exitCode on success',
      () async {
    final bridge = BodockRootBridge();
    final fake = _FakeProcess(
      exitCodeFuture: Future<int>.value(0),
      stdoutBytes: utf8.encode('hello-out'),
      stderrBytes: utf8.encode('warn-err'),
    )..closeStreams();

    bridge.processStarterOverride = (
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      ProcessStartMode mode = ProcessStartMode.normal,
    }) async =>
        fake;

    final result = await bridge.osLaunchProcess(
      'ok-tool',
      detached: false,
      timeout: const Duration(seconds: 5),
    );

    expect(result['ok'], isTrue);
    expect(result['exitCode'], 0);
    expect(result['stdout'], 'hello-out');
    expect(result['stderr'], 'warn-err');
    expect(fake.killed, isFalse);
  });

  test('osLaunchProcess(detached: true) starts detached process and returns pid',
      () async {
    final bridge = BodockRootBridge();
    final fake = _FakeProcess(
      pidValue: 9876,
      exitCodeFuture: Completer<int>().future,
    );

    ProcessStartMode? capturedMode;
    bridge.processStarterOverride = (
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      ProcessStartMode mode = ProcessStartMode.normal,
    }) async {
      capturedMode = mode;
      return fake;
    };

    final result = await bridge.osLaunchProcess(
      'detached-app',
      detached: true,
    );

    expect(capturedMode, ProcessStartMode.detached);
    expect(result['ok'], isTrue);
    expect(result['pid'], 9876);
  });
}
