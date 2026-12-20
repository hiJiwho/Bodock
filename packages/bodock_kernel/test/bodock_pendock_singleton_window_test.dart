import 'dart:async';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDetachedProcess implements Process {
  _FakeDetachedProcess(this._pid);

  final int _pid;

  @override
  Future<int> get exitCode =>
      throw StateError('The exitCode is not available for detached processes');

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

  group('Defect 3: Singleton-per-module native OS sub-window enforcement', () {
    test(
      'PenDock multi-click focuses existing live window instead of spawning duplicate, and re-opens after close',
      () async {
        var nextPid = 5000;
        var spawnCount = 0;
        final alivePids = <int>{};
        final focusedPids = <int>[];

        BodockNativeWindowLauncher.executablePathOverride =
            r'C:\Program Files\Bodock\launcher3_app.exe';
        BodockNativeWindowLauncher.processStarterOverride = (
          exe,
          args, {
          ProcessStartMode mode = ProcessStartMode.detached,
        }) async {
          spawnCount++;
          final pid = ++nextPid;
          alivePids.add(pid);
          return _FakeDetachedProcess(pid);
        };
        BodockNativeWindowLauncher.isProcessAliveOverride =
            (pid) async => alivePids.contains(pid);
        BodockNativeWindowLauncher.focusProcessWindowOverride = (pid) async {
          focusedPids.add(pid);
          return true;
        };

        // 1. First click spawns PenDock window (pid 5001).
        final first = await BodockNativeWindowLauncher.launch(
          moduleId: 'mod-pendock',
          role: 'class',
          title: 'PenDock',
        );
        expect(first.launched, isTrue);
        expect(first.focusedExisting, isFalse);
        expect(first.pid, 5001);
        expect(spawnCount, 1);

        // 2. Second & third clicks (including canonical alias) focus existing window.
        final second = await BodockNativeWindowLauncher.launch(
          moduleId: 'pendock',
          role: 'class',
          title: 'PenDock',
        );
        final third = await BodockNativeWindowLauncher.launch(
          moduleId: 'mod-pendock',
          role: 'class',
          title: 'PenDock',
        );
        expect(second.launched, isTrue);
        expect(second.focusedExisting, isTrue);
        expect(second.pid, 5001);
        expect(third.focusedExisting, isTrue);
        expect(third.pid, 5001);
        expect(spawnCount, 1);
        expect(focusedPids, <int>[5001, 5001]);

        // 3. Close PenDock window -> re-clicking opens a fresh window immediately
        //    even before the 500ms poll timer runs.
        alivePids.remove(5001);
        final reopened = await BodockNativeWindowLauncher.launch(
          moduleId: 'mod-pendock',
          role: 'class',
          title: 'PenDock',
        );
        expect(reopened.launched, isTrue);
        expect(reopened.focusedExisting, isFalse);
        expect(reopened.pid, 5002);
        expect(spawnCount, 2);
      },
    );

    test(
      'rapid concurrent double-clicks share in-flight launch and spawn only 1 process',
      () async {
        var spawnCount = 0;
        final gate = Completer<void>();

        BodockNativeWindowLauncher.executablePathOverride = 'launcher3_app.exe';
        BodockNativeWindowLauncher.processStarterOverride = (
          exe,
          args, {
          ProcessStartMode mode = ProcessStartMode.detached,
        }) async {
          spawnCount++;
          await gate.future;
          return _FakeDetachedProcess(6100 + spawnCount);
        };
        BodockNativeWindowLauncher.isProcessAliveOverride = (_) async => true;

        final f1 = BodockNativeWindowLauncher.launch(moduleId: 'mod-pendock');
        final f2 = BodockNativeWindowLauncher.launch(moduleId: 'pendock');
        final f3 = BodockNativeWindowLauncher.launch(moduleId: 'mod-pendock');
        gate.complete();

        final results = await Future.wait(<Future<BodockNativeWindowLaunchResult>>[
          f1,
          f2,
          f3,
        ]);

        expect(spawnCount, 1);
        expect(results.map((r) => r.pid).toSet(), <int?>{6101});
      },
    );

    test(
      'singleton applies across modules while distinct modules and distinct second-layer URLs stay independent',
      () async {
        var nextPid = 7000;
        final alivePids = <int>{};
        final focusedPids = <int>[];

        BodockNativeWindowLauncher.executablePathOverride = 'launcher3_app.exe';
        BodockNativeWindowLauncher.processStarterOverride = (
          exe,
          args, {
          ProcessStartMode mode = ProcessStartMode.detached,
        }) async {
          final pid = ++nextPid;
          alivePids.add(pid);
          return _FakeDetachedProcess(pid);
        };
        BodockNativeWindowLauncher.isProcessAliveOverride =
            (pid) async => alivePids.contains(pid);
        BodockNativeWindowLauncher.focusProcessWindowOverride = (pid) async {
          focusedPids.add(pid);
          return true;
        };

        final pen = await BodockNativeWindowLauncher.launch(moduleId: 'pendock');
        final eat = await BodockNativeWindowLauncher.launch(moduleId: 'meal');
        final eatAgain =
            await BodockNativeWindowLauncher.launch(moduleId: 'mod-meal');

        expect(pen.pid, 7001);
        expect(eat.pid, 7002);
        expect(eatAgain.pid, 7002);
        expect(eatAgain.focusedExisting, isTrue);
        expect(focusedPids, <int>[7002]);
        expect(
          BodockNativeWindowLauncher.openModuleIds.value,
          containsAll(<String>['pendock', 'meal']),
        );

        // Distinct second-layer URLs spawn separate windows; same URL focuses.
        final webA = await BodockNativeWindowLauncher.launch(
          moduleId: 'second-layer',
          url: 'https://example.com/a',
        );
        final webB = await BodockNativeWindowLauncher.launch(
          moduleId: 'second-layer',
          url: 'https://example.com/b',
        );
        final webAAgain = await BodockNativeWindowLauncher.launch(
          moduleId: 'second-layer',
          url: 'https://example.com/a',
        );
        expect(webA.pid, 7003);
        expect(webB.pid, 7004);
        expect(webAAgain.pid, 7003);
        expect(webAAgain.focusedExisting, isTrue);
      },
    );
  });
}
