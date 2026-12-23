import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_class/services/desktop_system_apps_service.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/services/platform_launcher_service.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeProcess implements Process {
  _FakeProcess({
    required this.pid,
    required this.exitCodeFuture,
    String stdoutText = '',
    String stderrText = '',
  })  : _stdout = Stream<List<int>>.value(utf8.encode(stdoutText)),
        _stderr = Stream<List<int>>.value(utf8.encode(stderrText));

  @override
  final int pid;

  final Future<int> exitCodeFuture;
  final Stream<List<int>> _stdout;
  final Stream<List<int>> _stderr;

  bool killed = false;
  ProcessSignal? killedWithSignal;

  @override
  Future<int> get exitCode => exitCodeFuture;

  @override
  Stream<List<int>> get stdout => _stdout;

  @override
  Stream<List<int>> get stderr => _stderr;

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    killedWithSignal = signal;
    return true;
  }
}

class _StubLauncherService extends PlatformLauncherService {
  _StubLauncherService(this._handler);

  final Future<List<LauncherItem>> Function(int callIndex) _handler;
  int callCount = 0;

  @override
  Future<List<LauncherItem>> getInstalledApps() {
    callCount++;
    return _handler(callCount);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DesktopSystemAppsService Windows scan hardening', () {
    tearDown(DesktopSystemAppsService.resetForTest);

    test('passes -NonInteractive and skips UNC shortcut targets in PowerShell script', () async {
      List<String>? capturedArgs;
      DesktopSystemAppsService.isWindowsOverride = true;
      DesktopSystemAppsService.windowsProcessRunnerOverride = (exe, args) async {
        capturedArgs = args;
        final payload = jsonEncode([
          {
            'name': 'Paint',
            'path': r'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Paint.lnk',
            'iconBase64': null,
          },
        ]);
        return ProcessResult(301, 0, payload, '');
      };

      final apps = await DesktopSystemAppsService.scanDesktopApps();
      expect(apps, hasLength(1));
      expect(capturedArgs, isNotNull);
      expect(capturedArgs, contains('-NoProfile'));
      expect(capturedArgs, contains('-NonInteractive'));
      expect(capturedArgs, containsAllInOrder(['-ExecutionPolicy', 'Bypass']));

      const script = DesktopSystemAppsService.windowsScanPowerShellScript;
      expect(script, contains(r"$target -notlike '\\*'"));
      expect(script, contains(r'Test-Path -LiteralPath $target'));
    });

    test('deduplicates concurrent Windows scans and clears in-flight future after completion', () async {
      var runnerCalls = 0;
      final gate = Completer<ProcessResult>();
      DesktopSystemAppsService.isWindowsOverride = true;
      DesktopSystemAppsService.windowsProcessRunnerOverride = (exe, args) {
        runnerCalls++;
        if (runnerCalls == 1) return gate.future;
        return Future.value(
          ProcessResult(
            302,
            0,
            jsonEncode([
              {
                'name': 'SecondScanApp',
                'path': r'C:\Programs\Second.lnk',
                'iconBase64': null,
              },
            ]),
            '',
          ),
        );
      };

      final f1 = DesktopSystemAppsService.scanDesktopApps();
      final f2 = DesktopSystemAppsService.scanDesktopApps();
      expect(runnerCalls, 1);

      gate.complete(
        ProcessResult(
          301,
          0,
          jsonEncode([
            {
              'name': 'SharedApp',
              'path': r'C:\Programs\Shared.lnk',
              'iconBase64': null,
            },
          ]),
          '',
        ),
      );

      final results = await Future.wait([f1, f2]);
      expect(runnerCalls, 1);
      expect(results[0].single.title, 'SharedApp');
      expect(results[1].single.title, 'SharedApp');

      // Once completed, a subsequent scan starts a fresh invocation.
      final next = await DesktopSystemAppsService.scanDesktopApps();
      expect(runnerCalls, 2);
      expect(next.single.title, 'SecondScanApp');
    });

    test('runProcessWithKill kills hung process on TimeoutException', () async {
      final neverExiting = Completer<int>();
      final fakeProc = _FakeProcess(
        pid: 9001,
        exitCodeFuture: neverExiting.future,
      );

      await expectLater(
        DesktopSystemAppsService.runProcessWithKill(
          'powershell',
          const ['-NonInteractive'],
          const Duration(milliseconds: 30),
          processStarter: (_, _) async => fakeProc,
        ),
        throwsA(isA<TimeoutException>()),
      );

      expect(fakeProc.killed, isTrue);
      expect(fakeProc.killedWithSignal, ProcessSignal.sigkill);
    });

    test('scanDesktopApps kills timed-out attempt 1 and succeeds on attempt 2', () async {
      final hungProc = _FakeProcess(
        pid: 9101,
        exitCodeFuture: Completer<int>().future,
      );
      final okProc = _FakeProcess(
        pid: 9102,
        exitCodeFuture: Future<int>.value(0),
        stdoutText: jsonEncode([
          {
            'name': 'RecoveredApp',
            'path': r'C:\Programs\Recovered.lnk',
            'iconBase64': null,
          },
        ]),
      );

      var startCount = 0;
      DesktopSystemAppsService.isWindowsOverride = true;
      DesktopSystemAppsService.windowsScanTimeout = const Duration(milliseconds: 35);
      DesktopSystemAppsService.windowsProcessStarterOverride = (exe, args) async {
        startCount++;
        return startCount == 1 ? hungProc : okProc;
      };

      final apps = await DesktopSystemAppsService.scanDesktopApps();
      expect(startCount, 2);
      expect(hungProc.killed, isTrue);
      expect(hungProc.killedWithSignal, ProcessSignal.sigkill);
      expect(okProc.killed, isFalse);
      expect(apps.single.title, 'RecoveredApp');
    });
  });

  group('HomeScreen non-blocking bootstrap and lazy rescan', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets(
      'bootstrap does not block Home render; opening drawer rescans when initial scan returned empty',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final initialGate = Completer<List<LauncherItem>>();
        final stubService = _StubLauncherService((callIndex) {
          if (callIndex == 1) return initialGate.future;
          return Future.value([
            LauncherItem(
              id: -5000,
              title: 'Windows Notepad',
              itemType: AospFavorites.itemTypeApplication,
              packageName: r'win:C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Notepad.lnk',
              colorValue: 0xFF334155,
            ),
          ]);
        });

        final engine = LauncherEngineClient(enableProcessSpawn: false);
        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(
              engineClient: engine,
              launcherService: stubService,
              fixedClock: DateTime(2026, 12, 23, 9, 0),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // Home workspace & drawer handle render even while initial OS scan is still pending.
        expect(stubService.callCount, 1);
        final handleFinder = find.byKey(const Key('all_apps_drawer_handle'));
        expect(handleFinder, findsOneWidget);

        // Complete initial scan with empty list (simulating startup scan failure).
        initialGate.complete(const []);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Opening the All Apps drawer triggers lazy rescan and surfaces the 'Windows 앱' tab.
        await tester.tap(handleFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byType(AllAppsDrawer), findsOneWidget);
        expect(stubService.callCount, 2);
        expect(find.text('Windows 앱'), findsOneWidget);
      },
    );
  });
}
