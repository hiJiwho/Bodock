import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeShellStoreProcess implements Process {
  _FakeShellStoreProcess({required this.pid});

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

  group('BodockClassShell _openStore launcher migration', () {
    test('bodock_class_shell.dart delegates _openStore() to BodockModuleLauncher.openById', () {
      final shellFile = File('lib/screens/bodock_class_shell.dart');
      expect(shellFile.existsSync(), isTrue);
      final src = shellFile.readAsStringSync();
      final match = RegExp(
        r'void _openStore\(\)\s*\{[\s\S]*?\n  \}',
      ).firstMatch(src);
      expect(match, isNotNull, reason: '_openStore() method should exist');
      final body = match!.group(0)!;
      expect(body, contains("BodockModuleLauncher.openById("));
      expect(body, contains("'sys-store'"));
      expect(body, contains('_storeDialogOpen = false'));
      expect(body, contains('_restoreShellFocus()'));
      expect(body, isNot(contains('showDialog<void>')));
    });

    testWidgets(
      'openById("sys-store") with shell fallbackManifest launches desktop OS sub-window without dialog',
      (tester) async {
        final manager = BodockModuleManager();
        final launchedArgs = <List<String>>[];
        var reEntryDone = false;

        BodockModuleLauncher.windowModeOverrideForTest =
            () => BodockWindowMode.desktopWindow;
        BodockNativeWindowLauncher.executablePathOverride = 'bodock_class.exe';
        BodockNativeWindowLauncher.processStarterOverride = (
          executable,
          arguments, {
          ProcessStartMode mode = ProcessStartMode.detached,
        }) async {
          launchedArgs.add(arguments);
          return _FakeShellStoreProcess(pid: 8201);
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
                      onOpenStore: () {},
                      fallbackModule: BodockModuleManifest(
                        id: 'sys-store',
                        name: 'Bodock 스토어',
                        version: BodockModuleManager.kBodockAppVersion,
                        layer: BodockLayer.sysmod,
                        entry: 'logic.js',
                      ),
                    ).whenComplete(() => reEntryDone = true);
                  },
                  child: const Text('Shell Open Store'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Shell Open Store'));
        await tester.pumpAndSettle();

        expect(reEntryDone, isTrue);
        expect(find.byType(Dialog), findsNothing);
        expect(launchedArgs, isNotEmpty);
        expect(launchedArgs.first.join(' '), contains('store'));
      },
    );

    testWidgets(
      'openById("sys-store") with webPopupWindow routes store to web popup opener',
      (tester) async {
        final manager = BodockModuleManager();
        String? openedModule;
        bool? isSysMod;

        BodockModuleLauncher.windowModeOverrideForTest =
            () => BodockWindowMode.webPopupWindow;
        BodockModuleLauncher.webPopupOpenerOverrideForTest = ({
          required String moduleId,
          required String title,
          required bool isSystemModule,
          VoidCallback? onClosed,
        }) {
          openedModule = moduleId;
          isSysMod = isSystemModule;
          return true;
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
                      onOpenStore: () {},
                    );
                  },
                  child: const Text('Shell Open Store Web'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Shell Open Store Web'));
        await tester.pumpAndSettle();

        expect(openedModule, 'store');
        expect(isSysMod, isFalse);
        expect(find.byType(Dialog), findsNothing);
      },
    );
  });
}
