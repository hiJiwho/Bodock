import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_class/screens/bodock_class_shell.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakePickerProcess implements Process {
  _FakePickerProcess({
    required Future<int> exitCodeFuture,
    String stdoutText = '',
  })  : _exitCodeFuture = exitCodeFuture,
        _stdout = StreamController<List<int>>(),
        _stderr = StreamController<List<int>>() {
    if (stdoutText.isNotEmpty) {
      _stdout.add(utf8.encode(stdoutText));
    }
  }

  final Future<int> _exitCodeFuture;
  final StreamController<List<int>> _stdout;
  final StreamController<List<int>> _stderr;
  bool killed = false;
  ProcessSignal? killedSignal;

  void closeStreams() {
    if (!_stdout.isClosed) _stdout.close();
    if (!_stderr.isClosed) _stderr.close();
  }

  @override
  Future<int> get exitCode => _exitCodeFuture;

  @override
  int get pid => 1234;

  @override
  Stream<List<int>> get stdout => _stdout.stream;

  @override
  Stream<List<int>> get stderr => _stderr.stream;

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    killedSignal = signal;
    closeStreams();
    return true;
  }
}

void main() {
  test('sanitizeNativePickerTitle strips quotes, dollar signs, backticks, and newlines',
      () {
    expect(
      BodockClassShell.sanitizeNativePickerTitle('배경 "선택" \$(calc) `x`\n라인'),
      '배경 선택 (calc) x 라인',
    );
    expect(BodockClassShell.sanitizeNativePickerTitle('  "\'\n  '), '이미지 선택');
  });

  test('buildNativeImagePickerCommand includes -NonInteractive and escaped title on Windows',
      () {
    final cmd = BodockClassShell.buildNativeImagePickerCommand(
      operatingSystem: 'windows',
      dialogTitle: '배경 "테스트" \$(whoami)',
    );
    expect(cmd, isNotNull);
    expect(cmd!.$1, 'powershell');
    expect(cmd.$2, contains('-NonInteractive'));
    expect(cmd.$2.last, contains(r"$d.Title = '배경 테스트 (whoami)';"));
  });

  test('runNativeImagePickerCommand kills hung picker with SIGKILL on timeout',
      () async {
    final fake = _FakePickerProcess(exitCodeFuture: Completer<int>().future);
    final result = await BodockClassShell.runNativeImagePickerCommand(
      executable: 'powershell',
      arguments: const ['-NoProfile'],
      timeout: const Duration(milliseconds: 50),
      processStarter: (_, _) async => fake,
    );

    expect(result, isNull);
    expect(fake.killed, isTrue);
    expect(fake.killedSignal, ProcessSignal.sigkill);
  });

  test('runNativeImagePickerCommand returns trimmed path on exitCode 0', () async {
    final fake = _FakePickerProcess(
      exitCodeFuture: Future<int>.value(0),
      stdoutText: '  C:\\Images\\wall.png\r\n',
    )..closeStreams();

    final result = await BodockClassShell.runNativeImagePickerCommand(
      executable: 'powershell',
      arguments: const ['-NoProfile'],
      timeout: const Duration(seconds: 5),
      processStarter: (_, _) async => fake,
    );

    expect(result, r'C:\Images\wall.png');
    expect(fake.killed, isFalse);
  });
}
