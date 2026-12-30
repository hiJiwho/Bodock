@Timeout(Duration(seconds: 60))
library;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

BodockModuleManifest _makeModule(String id, String name) => BodockModuleManifest(
      id: id,
      name: name,
      version: '0.9.8',
      layer: BodockLayer.firstmod,
      entry: 'native',
      category: 'classroom',
      description: name,
      ui: const BodockUiSpec(),
      roles: const <String>['class', 'teacher'],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockModalOverlayRegistry.instance.resetForTest();
  });

  group('W7: TaskDock / MsgDock / PenDock ESC close on pushed MaterialPageRoute', () {
    for (final spec in const <(String, String)>[
      ('mod-assessment', 'TaskDock'),
      ('mod-class-msg', 'MsgDock'),
      ('mod-pendock', 'PenDock'),
    ]) {
      testWidgets('${spec.$2} (${spec.$1}) closes on ESC KeyDown when pushed on root Navigator', (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        var closed = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    key: const Key('open_dock_btn'),
                    onPressed: () {
                      Navigator.of(ctx).push(
                        MaterialPageRoute<void>(
                          builder: (routeCtx) => Scaffold(
                            body: BodockIntegratedModuleView(
                              manager: manager,
                              module: _makeModule(spec.$1, spec.$2),
                              onClose: () {
                                closed = true;
                                Navigator.of(routeCtx).maybePop();
                              },
                            ),
                          ),
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Push the Dock route (rootNav.canPop() is now true!)
        await tester.tap(find.byKey(const Key('open_dock_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byType(BodockIntegratedModuleView), findsOneWidget);
        expect(closed, isFalse);

        // Send ESC KeyDown -> must invoke onClose and pop the Dock route
        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        expect(closed, isTrue);
        expect(find.byType(BodockIntegratedModuleView), findsNothing);
      });
    }

    testWidgets('ESC closes an open dialog first without closing the underlying Dock', (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      var dockClosed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockIntegratedModuleView(
              manager: manager,
              module: _makeModule('mod-assessment', 'TaskDock'),
              onClose: () => dockClosed = true,
            ),
          ),
        ),
      );
      await tester.pump();

      // Open a dialog on top of TaskDock
      final ctx = tester.element(find.byType(BodockIntegratedModuleView));
      showDialog<void>(
        context: ctx,
        builder: (dCtx) => const AlertDialog(
          title: Text('테스트 다이얼로그'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('테스트 다이얼로그'), findsOneWidget);

      // ESC should dismiss dialog, NOT close the Dock
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('테스트 다이얼로그'), findsNothing);
      expect(dockClosed, isFalse);
    });
  });
}
