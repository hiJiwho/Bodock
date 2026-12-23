import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_class/services/desktop_system_apps_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeProcess implements Process {
  _FakeProcess({
    Completer<int>? exitCodeCompleter,
    int? immediateExitCode,
  }) : _exitCompleter = exitCodeCompleter ?? Completer<int>() {
    _exitCompleter.future.whenComplete(_closeStreams);
    if (immediateExitCode != null && !_exitCompleter.isCompleted) {
      _exitCompleter.complete(immediateExitCode);
    }
  }

  final Completer<int> _exitCompleter;
  final StreamController<List<int>> _stdout = StreamController<List<int>>();
  final StreamController<List<int>> _stderr = StreamController<List<int>>();
  bool killed = false;

  void _closeStreams() {
    if (!_stdout.isClosed) _stdout.close();
    if (!_stderr.isClosed) _stderr.close();
  }

  @override
  Future<int> get exitCode => _exitCompleter.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    _closeStreams();
    return true;
  }

  @override
  int get pid => 424242;

  @override
  Stream<List<int>> get stderr => _stderr.stream;

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  Stream<List<int>> get stdout => _stdout.stream;
}

void main() {
  tearDown(DesktopSystemAppsService.resetForTest);

  test(
    'extractMacOsIconBase64 kills hung sips process on timeout and cleans up temp PNG',
    () async {
      final tmpDir = await Directory.systemTemp.createTemp('bodock_mac_sips_');
      addTearDown(() => tmpDir.delete(recursive: true));

      DesktopSystemAppsService.macOsSipsTimeout =
          const Duration(milliseconds: 50);
      late _FakeProcess spawned;
      String? recordedOutPath;

      final b64 = await DesktopSystemAppsService.extractMacOsIconBase64(
        '/Applications/Sample.app/Contents/Resources/AppIcon.icns',
        tempDir: tmpDir,
        processStarter: (exe, args) async {
          expect(exe, 'sips');
          final outIdx = args.indexOf('--out');
          recordedOutPath = args[outIdx + 1];
          // Simulate partial PNG written before hang.
          await File(recordedOutPath!).writeAsBytes([1, 2, 3, 4]);
          spawned = _FakeProcess();
          return spawned;
        },
      );

      expect(b64, isNull);
      expect(spawned.killed, isTrue);
      expect(recordedOutPath, isNotNull);
      expect(await File(recordedOutPath!).exists(), isFalse);
    },
  );

  test(
    'extractMacOsIconBase64 deletes temp PNG even when sips exits non-zero',
    () async {
      final tmpDir = await Directory.systemTemp.createTemp('bodock_mac_fail_');
      addTearDown(() => tmpDir.delete(recursive: true));

      String? recordedOutPath;
      final b64 = await DesktopSystemAppsService.extractMacOsIconBase64(
        '/Applications/Broken.app/Contents/Resources/AppIcon.icns',
        tempDir: tmpDir,
        processStarter: (exe, args) async {
          recordedOutPath = args[args.indexOf('--out') + 1];
          await File(recordedOutPath!).writeAsBytes([9, 9, 9]);
          return _FakeProcess(immediateExitCode: 1);
        },
      );

      expect(b64, isNull);
      expect(recordedOutPath, isNotNull);
      expect(await File(recordedOutPath!).exists(), isFalse);
    },
  );

  test(
    'extractMacOsIconBase64 returns Base64 PNG on success and deletes temp PNG',
    () async {
      final tmpDir = await Directory.systemTemp.createTemp('bodock_mac_ok_');
      addTearDown(() => tmpDir.delete(recursive: true));

      final fakePngBytes = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A];
      String? recordedOutPath;

      final b64 = await DesktopSystemAppsService.extractMacOsIconBase64(
        '/Applications/Good.app/Contents/Resources/AppIcon.icns',
        tempDir: tmpDir,
        processStarter: (exe, args) async {
          recordedOutPath = args[args.indexOf('--out') + 1];
          await File(recordedOutPath!).writeAsBytes(fakePngBytes);
          return _FakeProcess(immediateExitCode: 0);
        },
      );

      expect(b64, base64Encode(fakePngBytes));
      expect(recordedOutPath, isNotNull);
      expect(await File(recordedOutPath!).exists(), isFalse);
    },
  );

  test(
    'scanDesktopApps deduplicates concurrent macOS scans',
    () async {
      final appsDir = await Directory.systemTemp.createTemp('bodock_mac_apps_');
      addTearDown(() => appsDir.delete(recursive: true));
      final resDir = Directory('${appsDir.path}/Alpha.app/Contents/Resources');
      await resDir.create(recursive: true);
      await File('${resDir.path}/AppIcon.icns').writeAsBytes([0, 1, 2]);

      DesktopSystemAppsService.isWindowsOverride = false;
      DesktopSystemAppsService.isMacOsOverride = true;
      DesktopSystemAppsService.macOsAppsDirsOverride = [appsDir.path];

      var sipsCalls = 0;
      final gate = Completer<int>();
      DesktopSystemAppsService.macOsProcessStarterOverride = (exe, args) async {
        sipsCalls++;
        final outPath = args[args.indexOf('--out') + 1];
        await File(outPath).writeAsBytes([0x89, 0x50, 0x4E, 0x47]);
        return _FakeProcess(exitCodeCompleter: gate);
      };

      final f1 = DesktopSystemAppsService.scanDesktopApps();
      final f2 = DesktopSystemAppsService.scanDesktopApps();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      gate.complete(0);

      final results = await Future.wait([f1, f2]);
      expect(sipsCalls, 1);
      expect(results[0], hasLength(1));
      expect(results[1], hasLength(1));
      expect(results[0].first.title, 'Alpha');
    },
  );
}
