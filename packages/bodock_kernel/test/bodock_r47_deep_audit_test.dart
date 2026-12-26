@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/services/bell_schedule_calculator.dart';
import 'package:bodock_kernel/src/services/document_tools_service.dart';
import 'package:bodock_kernel/src/services/task_quick_parser.dart';
import 'package:bodock_kernel/src/ui/bodock_local_qr_view.dart';
import 'package:bodock_kernel/src/ui/bodock_noise_audio_stub.dart';
import 'package:bodock_kernel/src/ui/bodock_noise_meter_panel.dart';
import 'package:bodock_kernel/src/ui/bodock_pen_dock_export.dart';
import 'package:bodock_kernel/src/ui/bodock_team_scoreboard_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeProcess implements Process {
  _FakeProcess({
    this.autoExitCode,
    this.onStart,
  });

  final int? autoExitCode;
  final Future<void> Function()? onStart;
  final Completer<int> _exitCompleter = Completer<int>();
  final StreamController<List<int>> _stdout = StreamController<List<int>>();
  final StreamController<List<int>> _stderr = StreamController<List<int>>();
  int killCount = 0;
  ProcessSignal? lastSignal;
  bool _started = false;

  void _ensureStarted() {
    if (_started) return;
    _started = true;
    if (onStart != null) {
      unawaited(
        onStart!().then((_) {
          if (autoExitCode != null && !_exitCompleter.isCompleted) {
            _exitCompleter.complete(autoExitCode!);
          }
          if (!_stdout.isClosed) unawaited(_stdout.close());
          if (!_stderr.isClosed) unawaited(_stderr.close());
        }),
      );
    } else if (autoExitCode != null) {
      _exitCompleter.complete(autoExitCode!);
      unawaited(_stdout.close());
      unawaited(_stderr.close());
    }
  }

  @override
  Future<int> get exitCode {
    _ensureStarted();
    return _exitCompleter.future;
  }

  @override
  Stream<List<int>> get stdout {
    _ensureStarted();
    return _stdout.stream;
  }

  @override
  Stream<List<int>> get stderr {
    _ensureStarted();
    return _stderr.stream;
  }

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  int get pid => 12345;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCount++;
    lastSignal = signal;
    if (!_exitCompleter.isCompleted) {
      _exitCompleter.complete(-9);
    }
    if (!_stdout.isClosed) unawaited(_stdout.close());
    if (!_stderr.isClosed) unawaited(_stderr.close());
    return true;
  }
}

class _FakeNoiseMonitor implements BodockNoiseAudioMonitorPort {
  _FakeNoiseMonitor({
    this.startHandler,
    this.stopHandler,
  });

  Future<String?> Function(
    void Function(double db) onLevel,
    void Function(String message)? onError,
  )? startHandler;
  Future<void> Function()? stopHandler;

  int startCount = 0;
  int stopCount = 0;
  void Function(String message)? lastOnError;

  @override
  bool get isSupported => true;

  @override
  Future<String?> start(
    void Function(double db) onLevel, {
    void Function(String message)? onError,
  }) async {
    startCount++;
    lastOnError = onError;
    if (startHandler != null) {
      return startHandler!(onLevel, onError);
    }
    return null;
  }

  @override
  Future<void> stop() async {
    stopCount++;
    if (stopHandler != null) {
      await stopHandler!();
    }
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('R47 W1 — BodockNativePenEngine hardening', () {
    test('BodockPenStroke.fromJson ignores non-num & non-finite coords and normalizes fields', () {
      final stroke = BodockPenStroke.fromJson(<String, dynamic>{
        'p': [
          ['1.0', 2.0],
          [1.0, null],
          [true, 2.0],
          [double.nan, 1.0],
          [1.0, double.infinity],
          [double.negativeInfinity, 0.0],
          [3.0, 4.0],
        ],
        'c': '#ff0000',
        'w': -5.0,
        'e': true,
        'h': true,
      });
      expect(stroke.points, [const Offset(3.0, 4.0)]);
      expect(stroke.colorValue, 0xFF000000);
      expect(stroke.strokeWidth, 4.0);
      expect(stroke.isEraser, isTrue);
      expect(stroke.isHighlighter, isFalse);

      final badList = BodockPenStroke.fromJson(<String, dynamic>{
        'p': 'not-a-list',
        'w': double.nan,
        'c': double.infinity,
      });
      expect(badList.points, isEmpty);
      expect(badList.strokeWidth, 4.0);
      expect(badList.colorValue, 0xFF000000);
    });

    test('tryImportJson / tryImportNormalizedJson preserve state on corrupt JSON and handle overflow/bad surfaces', () {
      final ctrl = BodockPenController();
      addTearDown(ctrl.dispose);

      ctrl.beginStroke(const Offset(10, 10));
      ctrl.appendPoint(const Offset(20, 20));
      ctrl.endStroke();
      expect(ctrl.strokes, hasLength(1));

      expect(ctrl.tryImportJson('{corrupt'), isFalse);
      expect(ctrl.tryImportNormalizedJson('{corrupt', const Size(800, 600)), isFalse);
      expect(ctrl.strokes, hasLength(1));

      final overflowJson = jsonEncode(<String, dynamic>{
        'normalized': true,
        'strokes': [
          {
            'p': [
              [1e308, 0.5],
              [0.25, 0.5],
            ],
            'c': 0xFF112233,
            'w': 3.0,
          },
        ],
      });
      expect(ctrl.tryImportNormalizedJson(overflowJson, const Size(800, 600)), isTrue);
      expect(ctrl.strokes.single.points, [const Offset(200, 300)]);

      // Invalid surface falls back cleanly on exportNormalizedJson.
      expect(ctrl.exportNormalizedJson(Size.infinite), isNot(contains('Infinity')));
      expect(ctrl.exportNormalizedJson(const Size(double.nan, 100)), isNot(contains('NaN')));
    });

    testWidgets('empty freehand stroke does not throw StateError in paint', (tester) async {
      final ctrl = BodockPenController();
      addTearDown(ctrl.dispose);
      ctrl.tryImportJson(jsonEncode([
        {'p': [], 'c': 0xFF000000, 'w': 4.0},
      ]));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 200,
              child: BodockNativePenEngine(controller: ctrl),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('R47 W2 — BodockFloatingWindowController hardening', () {
    BodockModuleManifest manifest(String id) => BodockModuleManifest(
          id: id,
          name: id,
          version: '1.0.0',
          layer: BodockLayer.sysmod,
          entry: 'logic.js',
        );

    test('monotonic ids, minimized drag clamping, resize offset re-clamp, closeWindow notify, dispose safety', () {
      final controller = BodockFloatingWindowController();
      var notifies = 0;
      controller.addListener(() => notifies++);

      controller.openFloating(module: manifest('mod-a'), initialSize: const Size(520, 440));
      final id1 = controller.windows.single.id;
      controller.closeWindow(id1);
      controller.openFloating(module: manifest('mod-a'), initialSize: const Size(520, 440));
      final id2 = controller.windows.single.id;
      expect(id1, isNot(equals(id2)));

      // Missing id does not spuriously notify.
      final beforeMissing = notifies;
      controller.closeWindow('does-not-exist');
      expect(notifies, beforeMissing);

      // Minimized window clamps using 260px minimized width.
      controller.toggleMinimize(id2);
      controller.moveWindow(id2, const Offset(2000, 0), const Size(800, 600));
      expect(controller.windows.single.offset.dx, 540.0);

      // Unminimize, move near right edge, resize larger -> offset re-clamped.
      controller.toggleMinimize(id2);
      controller.moveWindow(id2, const Offset(2000, 0), const Size(800, 600));
      controller.resizeWindow(id2, const Offset(200, 0), const Size(800, 600));
      final entry = controller.windows.single;
      expect(entry.offset.dx + entry.size.width, lessThanOrEqualTo(800.0));

      // closeAll idempotency.
      final beforeCloseAll = notifies;
      controller.closeAll();
      controller.closeAll();
      expect(notifies, beforeCloseAll + 1);

      // Dispose safety: late calls must not throw.
      controller.dispose();
      expect(() => controller.openFloating(module: manifest('mod-b')), returnsNormally);
      expect(() => controller.bringToFront('x'), returnsNormally);
      expect(() => controller.moveWindow('x', const Offset(10, 10), const Size(800, 600)), returnsNormally);
      expect(() => controller.resizeWindow('x', const Offset(10, 10), const Size(800, 600)), returnsNormally);
      expect(() => controller.toggleMinimize('x'), returnsNormally);
      expect(() => controller.closeWindow('x'), returnsNormally);
      expect(controller.closeAll, returnsNormally);
    });
  });

  group('R47 W3 — BodockDocumentConverter killable timeout & temp cleanup', () {
    test('kills hung soffice process on timeout and cleans up staging/profile dirs', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_r47_w3_');
      addTearDown(() async {
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      });

      final hwpFile = File('${tmp.path}${Platform.pathSeparator}보고서 v1.2 #final.hwp');
      await hwpFile.writeAsString('dummy');
      final outDir = Directory('${tmp.path}${Platform.pathSeparator}out');

      _FakeProcess? hungProc;
      String? stageDirPath;
      String? profileDirPath;

      final converter = BodockDocumentConverter(
        isWindowsOverride: false,
        commandTimeout: const Duration(milliseconds: 40),
        processStarter: (exe, args) async {
          expect(exe, 'soffice');
          final outIdx = args.indexOf('--outdir');
          stageDirPath = args[outIdx + 1];
          for (final a in args) {
            if (a.startsWith('-env:UserInstallation=')) {
              profileDirPath = Uri.parse(a.substring('-env:UserInstallation='.length)).toFilePath();
            }
          }
          hungProc = _FakeProcess();
          return hungProc!;
        },
      );

      final result = await converter.convertHwpToPdf(
        hwpPath: hwpFile.path,
        outputDir: '${outDir.path}${Platform.pathSeparator}',
      );
      expect(result, isNull);
      expect(hungProc?.killCount, 1);
      expect(hungProc?.lastSignal, ProcessSignal.sigkill);
      expect(stageDirPath, isNotNull);
      expect(Directory(stageDirPath!).existsSync(), isFalse);
      if (profileDirPath != null) {
        expect(Directory(profileDirPath!).existsSync(), isFalse);
      }
    });

    test('does not return stale pre-existing PDF when soffice exits 0 without writing staged PDF', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_r47_w3_stale_');
      addTearDown(() async {
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      });

      final hwpFile = File('${tmp.path}${Platform.pathSeparator}sample.hwp');
      await hwpFile.writeAsString('dummy');
      final outDir = Directory('${tmp.path}${Platform.pathSeparator}out');
      await outDir.create(recursive: true);
      final stalePdf = File('${outDir.path}${Platform.pathSeparator}sample.pdf');
      await stalePdf.writeAsString('STALE');

      final converter = BodockDocumentConverter(
        isWindowsOverride: false,
        processStarter: (exe, args) async => _FakeProcess(autoExitCode: 0),
      );

      final result = await converter.convertHwpToPdf(
        hwpPath: hwpFile.path,
        outputDir: outDir.path,
      );
      expect(result, isNull);
    });
  });

  group('R47 W4 — BodockNoiseMeterPanel error & permission recovery', () {
    testWidgets('permission denial, start throw, stop throw, mid-session onError, and dispose during pending start', (tester) async {
      var mode = 'deny';
      final pendingStart = Completer<String?>();
      final monitor = _FakeNoiseMonitor(
        startHandler: (onLevel, onError) {
          switch (mode) {
            case 'deny':
              return Future<String?>.value('마이크 권한이 거부되었습니다.');
            case 'throw':
              return Future<String?>.error(Exception('getUserMedia boom'));
            case 'ok':
              return Future<String?>.value(null);
            case 'pending':
              return pendingStart.future;
          }
          return Future<String?>.value(null);
        },
        stopHandler: () async {
          if (mode == 'stopThrow') {
            throw StateError('close failed');
          }
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BodockNoiseMeterPanel(monitor: monitor),
            ),
          ),
        ),
      );
      await tester.pump();

      final toggle = find.byKey(const Key('bodock_noise_toggle_button'));

      // 1. Permission denial shows banner and keeps button usable.
      await tester.tap(toggle);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('bodock_noise_notice_banner')), findsOneWidget);
      expect(find.text('측정 시작'), findsOneWidget);

      // 2. Thrown exception from start() surfaces notice banner cleanly.
      mode = 'throw';
      await tester.tap(toggle);
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('bodock_noise_notice_banner')), findsOneWidget);
      expect(find.text('측정 시작'), findsOneWidget);

      // 3. Successful start -> mid-session onError stops and recovers.
      mode = 'ok';
      await tester.tap(toggle);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('측정 중지'), findsOneWidget);
      monitor.lastOnError?.call('마이크 연결이 끊어졌습니다.');
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('측정 시작'), findsOneWidget);
      expect(find.text('마이크 연결이 끊어졌습니다.'), findsOneWidget);

      // 4. Stop throw resets listening state without unhandled exception.
      mode = 'ok';
      await tester.tap(toggle);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('측정 중지'), findsOneWidget);
      mode = 'stopThrow';
      await tester.tap(toggle);
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(find.text('측정 시작'), findsOneWidget);

      // 5. Dispose while start() is pending calls stop() and avoids setState-after-dispose.
      mode = 'pending';
      await tester.tap(toggle);
      await tester.pump();
      final stopBeforeDispose = monitor.stopCount;
      await tester.pumpWidget(const SizedBox.shrink());
      expect(monitor.stopCount, greaterThan(stopBeforeDispose));
      pendingStart.complete(null);
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    });
  });

  group('R47 Alias & W6~W13 regressions', () {
    test('cloud-core & sys-cloud resolve to canonical display name 클라우드 코어', () {
      expect(bodockDisplayName('cloud-core', fallback: 'fb'), '클라우드 코어');
      expect(bodockDisplayName('sys-cloud', fallback: 'fb'), '클라우드 코어');
      expect(BodockPluginBrand.of('cloud-core').displayName, '클라우드 코어');
      expect(bodockDisplayName('cloud'), 'CloudDock');
      expect(bodockDisplayName('mod-cloud'), 'CloudDock');
    });

    test('BodockLocalQrView handles >271 UTF-8 bytes without crashing', () async {
      // Tested via pure matrix encoding guard + widget fallback.
      expect(() => BodockQrMatrix.encode('가' * 91), throwsArgumentError);
    });

    testWidgets('BodockLocalQrView renders fallback widget on oversized payload', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockLocalQrView(data: '가' * 91, size: 120),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('QR 용량 초과'), findsOneWidget);
    });

    test('BellScheduleCalculator wraps midnight and rejects malformed times', () {
      expect(BellScheduleCalculator.formatMinutes(1455), '00:15');
      expect(BellScheduleCalculator.formatMinutes(1440), '00:00');
      expect(BellScheduleCalculator.parseTimeToMinutes('08:30:99'), isNull);
      expect(BellScheduleCalculator.parseTimeToMinutes('08:30:abc'), isNull);
      expect(BellScheduleCalculator.parseTimeToMinutes('+8:30'), isNull);
      expect(BellScheduleCalculator.parseTimeToMinutes('8:30'), 510);
    });

    test('TaskQuickParser ignores out-of-range D-99999999 token', () {
      final parsed = TaskQuickParser.parse(
        'D-99999999 수학 과제',
        now: DateTime(2026, 12, 26),
      );
      expect(parsed.dday, isNull);
      expect(parsed.title, contains('D-99999999'));
    });

    test('bodock_pen_dock_export handles invalid pageGap and strips control chars', () {
      final svg = buildBodockPenAllPagesSvg(
        pages: [const []],
        pageGap: double.nan,
        title: 'Test\x00<"&>',
      );
      expect(svg, isNot(contains('NaN')));
      expect(svg, contains('&lt;&quot;&amp;&gt;'));
      expect(svg, isNot(contains('\x00')));
    });

    test('BodockBackupExportService blocks api_key/credential/bearer keys', () {
      expect(BodockBackupExportService.isBlockedKey('bodock_api_key_v1'), isTrue);
      expect(BodockBackupExportService.isBlockedKey('custom_credential'), isTrue);
      expect(BodockBackupExportService.isBlockedKey('auth_bearer_cache'), isTrue);
    });

    testWidgets('BodockTeamScoreboardPanel recovers from non-num score elements', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_team_scoreboard_state_v1': jsonEncode({
          'teamCount': 5,
          'scores': ['bad', 3, null, 7],
        }),
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: BodockTeamScoreboardPanel()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    });
  });
}
