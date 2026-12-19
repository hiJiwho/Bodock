import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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

  group('Defect 1: Windows module window close -> home input & focus recovery',
      () {
    test(
      'restores home window focus automatically when the last native module sub-window exits',
      () async {
        final aliveByPid = <int, bool>{1001: true, 1002: true};
        var nextPid = 1001;
        var restoreCount = 0;

        BodockNativeWindowLauncher.executablePathOverride =
            r'C:\Program Files\Bodock\launcher3_app.exe';
        BodockNativeWindowLauncher.processStarterOverride = (
          exe,
          args, {
          ProcessStartMode mode = ProcessStartMode.detached,
        }) async {
          return _FakeDetachedProcess(nextPid++);
        };
        BodockNativeWindowLauncher.isProcessAliveOverride =
            (pid) async => aliveByPid[pid] ?? false;
        BodockNativeWindowLauncher.restoreHomeFocusOverride = () async {
          restoreCount++;
        };

        final r1 = await BodockNativeWindowLauncher.launch(
          moduleId: 'meal',
          role: 'class',
          title: 'EatDock',
        );
        final r2 = await BodockNativeWindowLauncher.launch(
          moduleId: 'timetable',
          role: 'class',
          title: 'TimetableDock',
        );
        expect(r1.launched, isTrue);
        expect(r2.launched, isTrue);
        expect(restoreCount, 0);

        // Close first module window: another is still open, so don't steal focus yet.
        aliveByPid[1001] = false;
        await BodockNativeWindowLauncher.pollActiveProcesses();
        expect(BodockNativeWindowLauncher.openModuleIds.value, {'timetable'});
        expect(restoreCount, 0);

        // Close last module window: home focus MUST be restored.
        aliveByPid[1002] = false;
        await BodockNativeWindowLauncher.pollActiveProcesses();
        expect(BodockNativeWindowLauncher.openModuleIds.value, isEmpty);
        expect(restoreCount, 1);
      },
    );

    testWidgets(
      'closing desktop fallback module overlay leaves no barrier and home buttons remain clickable',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        BodockNativeWindowLauncher.executablePathOverride = 'launcher3_app.exe';
        BodockNativeWindowLauncher.processStarterOverride = (
          exe,
          args, {
          ProcessStartMode mode = ProcessStartMode.detached,
        }) async {
          throw const ProcessException('launcher3_app.exe', <String>[], 'fail');
        };

        final manager = BodockModuleManager();
        const module = BodockModuleManifest(
          id: 'meal',
          name: 'EatDock',
          version: '0.9.7',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        var homeClicks = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    ElevatedButton(
                      key: const Key('open_module_btn'),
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
                      child: const Text('모듈 열기'),
                    ),
                    ElevatedButton(
                      key: const Key('home_action_btn'),
                      onPressed: () => homeClicks++,
                      child: const Text('홈 버튼'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // Repeat open -> close -> click home button 3 consecutive times.
        for (var i = 1; i <= 3; i++) {
          await tester.tap(find.byKey(const Key('open_module_btn')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('bodock_integrated_close_button')),
              findsOneWidget);

          await tester
              .tap(find.byKey(const Key('bodock_integrated_close_button')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('bodock_integrated_close_button')),
              findsNothing);

          await tester.tap(find.byKey(const Key('home_action_btn')));
          await tester.pump();
          expect(homeClicks, i);
        }
      },
    );
  });

  group('Defect 2: Desktop home summary widget infinite loading guard', () {
    final summaryModule = BodockModuleManifest.fromJson(<String, dynamic>{
      'id': 'today-summary-widget',
      'name': '오늘의 요약 위젯',
      'version': '0.9.7',
      'tier': 'third',
      'format': 'web.BDM',
      'entry': 'index.html',
      'hasWidget': true,
      'widget': <String, dynamic>{
        'enabled': true,
        'entry': 'widget.html',
        'defaultSpanX': 2,
        'defaultSpanY': 2,
      },
    });

    const stuckHtml = '''
<!DOCTYPE html>
<html>
  <body>
    <div id="widget_card">오늘의 요약 위젯</div>
    <div id="widget_status">위젯 데이터를 불러오는 중...</div>
  </body>
</html>
''';

    testWidgets(
      'transitions from stuck loading placeholder to empty state with retry, and recovers on retry',
      (tester) async {
        final manager = BodockModuleManager();
        final controller = BodockNativeWebViewController()
          ..headlessJsEvaluator = (_) async => 'ready';
        var domState = 'stuck';
        controller.headlessJsEvaluator = (script) async {
          if (script.contains('위젯 데이터를 불러오는 중')) {
            return domState;
          }
          return null;
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 320,
                height: 220,
                child: BodockDesktopWebWidgetHost(
                  manager: manager,
                  module: summaryModule,
                  html: stuckHtml,
                  controller: controller,
                  loadTimeout: const Duration(milliseconds: 500),
                  dataWatchdogTimeout: const Duration(milliseconds: 120),
                ),
              ),
            ),
          ),
        );

        await tester.pump();
        // Wait past watchdog timeout so stuck DOM transitions to empty fallback.
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();

        expect(find.byKey(const Key('bodock_desktop_widget_fallback')),
            findsOneWidget);
        expect(find.text('표시할 위젯 데이터가 없습니다.'), findsOneWidget);
        expect(find.byKey(const Key('bodock_desktop_widget_retry_button')),
            findsOneWidget);

        // Simulate data becoming ready and tap retry.
        domState = 'ready';
        await tester
            .tap(find.byKey(const Key('bodock_desktop_widget_retry_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();

        expect(find.byKey(const Key('bodock_desktop_widget_fallback')),
            findsNothing);

        controller.dispose();
      },
    );

    testWidgets(
      'shows error state with retry button when WebView reports an error',
      (tester) async {
        final manager = BodockModuleManager();
        final controller = BodockNativeWebViewController()
          ..headlessJsEvaluator = (_) async => 'ready';

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 320,
                height: 220,
                child: BodockDesktopWebWidgetHost(
                  manager: manager,
                  module: summaryModule,
                  html: stuckHtml,
                  controller: controller,
                  loadTimeout: const Duration(seconds: 5),
                  dataWatchdogTimeout: const Duration(seconds: 5),
                ),
              ),
            ),
          ),
        );

        await tester.pump();
        controller.reportError('WebView2 init failed');
        await tester.pump();

        expect(find.byKey(const Key('bodock_desktop_widget_fallback')),
            findsOneWidget);
        expect(find.text('위젯 데이터를 불러오지 못했습니다.'), findsOneWidget);
        expect(find.byKey(const Key('bodock_desktop_widget_retry_button')),
            findsOneWidget);

        controller.dispose();
      },
    );

    testWidgets(
      'bridges school.getProfile and timetable.getToday JS IPC messages back via __bodockResolve',
      (tester) async {
        final manager = BodockModuleManager();
        manager.configureComciganForTest(
          cachedTodayTimetable: <String, dynamic>{
            'periods': <Map<String, dynamic>>[
              {'period': 1, 'subject': '국어'},
            ],
          },
        );
        final controller = BodockNativeWebViewController();
        final evalLog = <String>[];
        controller.headlessJsEvaluator = (script) async {
          evalLog.add(script);
          return 'ready';
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 320,
                height: 220,
                child: BodockDesktopWebWidgetHost(
                  manager: manager,
                  module: summaryModule,
                  html: stuckHtml,
                  controller: controller,
                  loadTimeout: const Duration(seconds: 5),
                  dataWatchdogTimeout: const Duration(seconds: 5),
                ),
              ),
            ),
          ),
        );

        await tester.pump();

        controller.dispatchJsMessage(
          jsonEncode(<String, dynamic>{
            'id': 'req_1',
            'namespace': 'timetable',
            'method': 'getToday',
            'params': <String, dynamic>{},
          }),
        );
        await tester.pump();

        expect(
          evalLog.any(
            (s) => s.contains('__bodockResolve') && s.contains('req_1') && s.contains('국어'),
          ),
          isTrue,
        );

        controller.dispose();
      },
    );

    testWidgets(
      'BodockNativeWebView exposes retry button on load timeout',
      (tester) async {
        final controller = BodockNativeWebViewController()
          ..headlessJsEvaluator = (_) async => null;
        var retried = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockNativeWebView(
                controller: controller,
                // Neither initialHtml nor initialUrl -> pageFinished won't fire,
                // simulating a stalled WebView2 load.
                loadTimeout: const Duration(milliseconds: 100),
                onRetry: () => retried = true,
              ),
            ),
          ),
        );

        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byKey(const Key('bodock_native_webview_error')),
            findsOneWidget);
        expect(find.byKey(const Key('bodock_native_webview_retry_button')),
            findsOneWidget);

        await tester
            .tap(find.byKey(const Key('bodock_native_webview_retry_button')));
        await tester.pump();
        expect(retried, isTrue);

        controller.dispose();
      },
    );
  });
}
