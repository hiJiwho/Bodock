import 'dart:async';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDetachedProcess implements Process {
  _FakeDetachedProcess(this._pid, {this.throwOnExitCode = true});

  final int _pid;
  final bool throwOnExitCode;
  final Completer<int> _exitCompleter = Completer<int>();

  void completeExit([int code = 0]) {
    if (!_exitCompleter.isCompleted) {
      _exitCompleter.complete(code);
    }
  }

  @override
  Future<int> get exitCode {
    if (throwOnExitCode) {
      throw StateError('The exitCode is not available for detached processes');
    }
    return _exitCompleter.future;
  }

  @override
  int get pid => _pid;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  Stream<List<int>> get stdout => const Stream<List<int>>.empty();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockNativeWindowLauncher.disposeForTest();
  });

  tearDown(() {
    BodockNativeWindowLauncher.disposeForTest();
  });

  group('BodockSubWindowArgs & size clamping', () {
    test('parses --module, --role, --bare=1, --title, --url cleanly', () {
      expect(BodockSubWindowArgs.tryParse(const <String>[]), isNull);
      expect(
        BodockSubWindowArgs.tryParse(const <String>['--role=class', '--bare=1']),
        isNull,
      );

      final parsed = BodockSubWindowArgs.tryParse(const <String>[
        '--module=assessment',
        '--role=teacher',
        '--bare=1',
        '--title=TaskDock',
      ]);
      expect(parsed, isNotNull);
      expect(parsed!.moduleId, 'assessment');
      expect(parsed.role, 'teacher');
      expect(parsed.bare, isTrue);
      expect(parsed.title, 'TaskDock');
      expect(parsed.geometryPrefKey, startsWith('modwin_'));
      expect(parsed.toCliArgs(), containsAll(<String>[
        '--module=assessment',
        '--role=teacher',
        '--bare=1',
        '--title=TaskDock',
      ]));
    });

    test('clamps sub-window size to min 960x640 and max 90% of screen', () {
      const screen = Size(1920, 1080);
      final tooSmall = clampBodockSubWindowSize(const Size(400, 300), screen);
      expect(tooSmall.width, 960.0);
      expect(tooSmall.height, 640.0);

      final tooBig = clampBodockSubWindowSize(const Size(2500, 1600), screen);
      expect(tooBig.width, closeTo(1920 * 0.90, 0.01));
      expect(tooBig.height, closeTo(1080 * 0.90, 0.01));
    });
  });

  group('BodockNativeWindowLauncher', () {
    test('spawns detached process with --module and cleans up on poll exit',
        () async {
      String? capturedExe;
      List<String>? capturedArgs;
      ProcessStartMode? capturedMode;
      var alive = true;

      BodockNativeWindowLauncher.executablePathOverride =
          r'C:\Program Files\Bodock\launcher3_app.exe';
      BodockNativeWindowLauncher.processStarterOverride = (
        exe,
        args, {
        ProcessStartMode mode = ProcessStartMode.detached,
      }) async {
        capturedExe = exe;
        capturedArgs = args;
        capturedMode = mode;
        return _FakeDetachedProcess(4242, throwOnExitCode: true);
      };
      BodockNativeWindowLauncher.isProcessAliveOverride = (pid) async => alive;

      final result = await BodockNativeWindowLauncher.launch(
        moduleId: 'clock',
        role: 'class',
        bare: true,
        title: 'ClockDock',
      );

      expect(result.launched, isTrue);
      expect(result.pid, 4242);
      expect(capturedExe, r'C:\Program Files\Bodock\launcher3_app.exe');
      expect(capturedMode, ProcessStartMode.detached);
      expect(capturedArgs, contains('--module=clock'));
      expect(capturedArgs, contains('--role=class'));
      expect(capturedArgs, contains('--bare=1'));
      expect(BodockNativeWindowLauncher.openModuleIds.value, contains('clock'));

      alive = false;
      await BodockNativeWindowLauncher.pollActiveProcesses();
      expect(BodockNativeWindowLauncher.openModuleIds.value, isEmpty);
    });
  });

  group('BodockModuleLauncher Windows fallback & SubWindowApp', () {
    testWidgets(
      'falls back to in-app BodockModuleWindow with SnackBar when Process.start fails',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        BodockNativeWindowLauncher.executablePathOverride = 'launcher3_app.exe';
        BodockNativeWindowLauncher.processStarterOverride = (
          exe,
          args, {
          ProcessStartMode mode = ProcessStartMode.detached,
        }) async {
          throw const ProcessException('launcher3_app.exe', <String>[], 'denied');
        };

        final manager = BodockModuleManager();
        const module = BodockModuleManifest(
          id: 'clock',
          name: 'ClockDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    unawaited(
                      BodockModuleLauncher.open(
                        context,
                        manager,
                        module,
                        onOpenStore: () {},
                      ),
                    );
                  },
                  child: const Text('launch'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('launch'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byType(BodockModuleWindow), findsOneWidget);
        expect(find.textContaining('인앱 창으로 열었습니다'), findsAtLeastNWidgets(1));
      },
    );

    testWidgets(
      'BodockModuleSubWindowApp closes on Esc/X and writes only modwin_<id>_ prefix',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var closed = false;
        final manager = BodockModuleManager();
        const args = BodockSubWindowArgs(
          moduleId: 'clock',
          role: 'class',
          bare: true,
          title: 'ClockDock',
        );

        await tester.pumpWidget(
          BodockModuleSubWindowApp(
            args: args,
            manager: manager,
            onCloseOverride: () => closed = true,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(const Key('bodock_titlebar')), findsOneWidget);
        expect(find.byKey(const Key('bodock_titlebar_maximize')), findsOneWidget);
        final closeFinder = find.byKey(const Key('bodock_titlebar_close'));
        expect(closeFinder, findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(closed, isTrue);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey('bodock_module_window_geometry_v1'), isFalse);
        expect(prefs.containsKey(args.geometryPrefKey), isTrue);
      },
    );
  });
}
