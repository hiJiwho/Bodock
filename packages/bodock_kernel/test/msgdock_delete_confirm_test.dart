@Timeout(Duration(seconds: 60))
library;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

BodockModuleManifest _msgDockModule() => const BodockModuleManifest(
      id: 'mod-class-msg',
      name: 'MsgDock',
      version: '0.9.8',
      layer: BodockLayer.firstmod,
      entry: 'native',
      category: 'classroom',
      description: '학급 쪽지',
      ui: BodockUiSpec(),
      roles: <String>['class', 'teacher'],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockModalOverlayRegistry.instance.resetForTest();
  });

  group('W8: MsgDock delete confirmation dialog and immediate UI refresh', () {
    testWidgets(
      'cancel preserves message; confirm deletes immediately and updates count to 0',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        final rtdbCalls = <Map<String, dynamic>>[];
        manager.syscalls.registerService('sys-rtdb', (method, params) async {
          rtdbCalls.add(<String, dynamic>{'method': method, 'params': params});
          return <String, dynamic>{'ok': true};
        });

        await manager.syscalls.kvSet('mod-class-msg', 'local_messages_default', [
          <String, dynamic>{
            'id': 'msg-1001',
            'text': '4교시 음악실로 이동하세요',
            'sender': '김교사',
            'targetClass': 'ALL',
            'priority': '일반',
            'pinned': false,
            'time': '11:20',
          },
        ]);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                manager: manager,
                module: _msgDockModule(),
                initialParams: const <String, dynamic>{'ackPollIntervalMs': 0},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('전송된 쪽지 (1)'), findsOneWidget);
        expect(find.text('4교시 음악실로 이동하세요'), findsOneWidget);

        // 1) Tap delete -> dialog shown -> cancel keeps message
        await tester.tap(find.byTooltip('삭제'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bodock_msg_delete_dialog')), findsOneWidget);
        expect(find.text('이 쪽지를 삭제할까요?'), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_msg_delete_cancel')));
        await tester.pumpAndSettle();

        expect(find.text('전송된 쪽지 (1)'), findsOneWidget);
        expect(find.text('4교시 음악실로 이동하세요'), findsOneWidget);
        expect(
          rtdbCalls.where((c) => c['method'] == 'deleteClassMessage'),
          isEmpty,
        );

        // 2) Tap delete -> confirm -> immediately shows 전송된 쪽지 (0)
        await tester.tap(find.byTooltip('삭제'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('bodock_msg_delete_confirm')));
        await tester.pumpAndSettle();

        expect(find.text('전송된 쪽지 (0)'), findsOneWidget);
        expect(find.text('4교시 음악실로 이동하세요'), findsNothing);
        expect(
          rtdbCalls.any((c) => c['method'] == 'deleteClassMessage'),
          isTrue,
        );
      },
    );

    testWidgets(
      'RTDB delete failure rolls back message list and displays failure SnackBar',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        manager.syscalls.registerService('sys-rtdb', (method, params) async {
          if (method == 'deleteClassMessage') {
            return <String, dynamic>{'ok': false, 'error': 'network_error'};
          }
          return <String, dynamic>{'ok': true};
        });

        await manager.syscalls.kvSet('mod-class-msg', 'local_messages_default', [
          <String, dynamic>{
            'id': 'msg-2002',
            'text': '롤백 검증 쪽지',
            'sender': '박교사',
            'targetClass': 'ALL',
            'priority': '중요',
            'pinned': false,
            'time': '13:05',
          },
        ]);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                manager: manager,
                module: _msgDockModule(),
                initialParams: const <String, dynamic>{'ackPollIntervalMs': 0},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('전송된 쪽지 (1)'), findsOneWidget);

        await tester.tap(find.byTooltip('삭제'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('bodock_msg_delete_confirm')));
        await tester.pumpAndSettle();

        expect(find.text('전송된 쪽지 (1)'), findsOneWidget);
        expect(find.text('롤백 검증 쪽지'), findsOneWidget);
        expect(
          find.text('쪽지 삭제에 실패했습니다. 다시 시도해 주세요.'),
          findsOneWidget,
        );
      },
    );
  });
}
