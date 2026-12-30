import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStoreLaunchProcess implements Process {
  _FakeStoreLaunchProcess({required this.pid});

  @override
  final int pid;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
    BodockNativeWindowLauncher.disposeForTest();
    BodockModuleLauncher.windowModeOverrideForTest = null;
    BodockModuleLauncher.webPopupOpenerOverrideForTest = null;
  });

  tearDown(() {
    BodockNativeWindowLauncher.disposeForTest();
    BodockModuleLauncher.windowModeOverrideForTest = null;
    BodockModuleLauncher.webPopupOpenerOverrideForTest = null;
  });

  group('Store unified window launch', () {
    testWidgets(
      'desktopWindow: openById("sys-store") launches OS sub-window instead of onOpenStore modal',
      (tester) async {
        final manager = BodockModuleManager();
        var onOpenStoreCalled = 0;
        final launchedArgs = <List<String>>[];

        BodockModuleLauncher.windowModeOverrideForTest =
            () => BodockWindowMode.desktopWindow;
        BodockNativeWindowLauncher.executablePathOverride = 'bodock_class.exe';
        BodockNativeWindowLauncher.processStarterOverride = (
          executable,
          arguments, {
          ProcessStartMode mode = ProcessStartMode.detached,
        }) async {
          launchedArgs.add(arguments);
          return _FakeStoreLaunchProcess(pid: 8100);
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    BodockModuleLauncher.openById(
                      context,
                      manager,
                      'sys-store',
                      onOpenStore: () => onOpenStoreCalled++,
                    );
                  },
                  child: const Text('Open Store'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Store'));
        await tester.pumpAndSettle();

        expect(onOpenStoreCalled, 0);
        expect(launchedArgs, isNotEmpty);
        expect(launchedArgs.first.join(' '), contains('store'));
      },
    );

    testWidgets(
      'webPopupWindow: open("store") calls web popup opener with isSystemModule=false',
      (tester) async {
        final manager = BodockModuleManager();
        var onOpenStoreCalled = 0;
        String? popupModuleId;
        bool? popupIsSystemModule;

        BodockModuleLauncher.windowModeOverrideForTest =
            () => BodockWindowMode.webPopupWindow;
        BodockModuleLauncher.webPopupOpenerOverrideForTest = ({
          required String moduleId,
          required String title,
          required bool isSystemModule,
          VoidCallback? onClosed,
        }) {
          popupModuleId = moduleId;
          popupIsSystemModule = isSystemModule;
          return true;
        };

        final storeManifest = BodockModuleManifest(
          id: 'sys-store',
          name: 'Bodock 스토어',
          version: BodockModuleManager.kBodockAppVersion,
          layer: BodockLayer.sysmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    BodockModuleLauncher.open(
                      context,
                      manager,
                      storeManifest,
                      onOpenStore: () => onOpenStoreCalled++,
                    );
                  },
                  child: const Text('Open Store Web'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Store Web'));
        await tester.pumpAndSettle();

        expect(onOpenStoreCalled, 0);
        expect(popupModuleId, 'store');
        expect(popupIsSystemModule, isFalse);
        expect(find.text('팝업이 차단되어 인앱 창으로 열었습니다'), findsNothing);
      },
    );

    testWidgets(
      'webPopupWindow: when popup is blocked, shows fallback SnackBar and opens in-app view',
      (tester) async {
        final manager = BodockModuleManager();
        var onOpenStoreCalled = 0;
        var popupAttempted = false;

        BodockModuleLauncher.windowModeOverrideForTest =
            () => BodockWindowMode.webPopupWindow;
        BodockModuleLauncher.webPopupOpenerOverrideForTest = ({
          required String moduleId,
          required String title,
          required bool isSystemModule,
          VoidCallback? onClosed,
        }) {
          popupAttempted = true;
          return false;
        };

        final storeManifest = BodockModuleManifest(
          id: 'sys-store',
          name: 'Bodock 스토어',
          version: BodockModuleManager.kBodockAppVersion,
          layer: BodockLayer.sysmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    BodockModuleLauncher.open(
                      context,
                      manager,
                      storeManifest,
                      onOpenStore: () => onOpenStoreCalled++,
                    );
                  },
                  child: const Text('Open Store Blocked'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Store Blocked'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(popupAttempted, isTrue);
        expect(onOpenStoreCalled, 0);
        expect(find.text('팝업이 차단되어 인앱 창으로 열었습니다'), findsOneWidget);
      },
    );
  });
}
