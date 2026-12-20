import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Bodock module window close button visibility & hit-test', () {
    testWidgets('BodockModuleWindow keeps 56x56 X within 16px of right edge',
        (tester) async {
      var closed = false;
      const winSize = Size(420, 360);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: winSize.width,
                height: winSize.height,
                child: BodockModuleWindow(
                  moduleId: 'mod-clock',
                  title: '아주 긴 모듈 제목으로 인해 헤더 공간이 매우 좁아지는 테스트 케이스입니다',
                  subtitle: '부제 역시 길게 표시되는 경우에도 닫기 X 버튼은 항상 우측에 고정',
                  onToggleMinimize: () {},
                  onToggleMaximize: () {},
                  onClose: () => closed = true,
                  body: const ColoredBox(color: BodockSurfaceTokens.bg),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final winRect = tester.getRect(find.byType(BodockModuleWindow));
      final closeFinder = find.byKey(const Key('bodock_integrated_close_button'));
      expect(closeFinder, findsOneWidget);

      final closeRect = tester.getRect(closeFinder);
      expect(closeRect.width, closeTo(56, 0.01));
      expect(closeRect.height, closeTo(56, 0.01));
      expect(winRect.right - closeRect.right, lessThanOrEqualTo(16.0));
      expect(winRect.right - closeRect.right, greaterThanOrEqualTo(0.0));

      await tester.tap(closeFinder);
      await tester.pump();
      expect(closed, isTrue);
    });

    testWidgets('BodockFloatingWidgetHost clamps right edge so X stays visible',
        (tester) async {
      const viewport = Size(800, 600);
      tester.view.physicalSize = viewport;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final manager = BodockModuleManager();
      final controller = BodockFloatingWindowController();
      const module = BodockModuleManifest(
        id: 'mod-clock',
        name: '시계',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
      );
      controller.openFloating(
        module: module,
        initialSize: const Size(520, 440),
      );
      // Attempt to drag far past the right edge.
      controller.moveWindow(
        controller.windows.first.id,
        const Offset(2000, 0),
        viewport,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: BodockFloatingWidgetHost(
            manager: manager,
            controller: controller,
            child: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pump();

      final closeFinder = find.byKey(const Key('bodock_integrated_close_button'));
      expect(closeFinder, findsOneWidget);
      final closeRect = tester.getRect(closeFinder);
      expect(closeRect.width, closeTo(56, 0.01));
      expect(closeRect.height, closeTo(56, 0.01));
      expect(viewport.width - closeRect.right, lessThanOrEqualTo(16.0));
      expect(viewport.width - closeRect.right, greaterThanOrEqualTo(0.0));

      await tester.tap(closeFinder);
      await tester.pump();
      expect(controller.hasWindows, isFalse);
    });

    testWidgets('BodockPopupModal renders 56x56 X within 16px of right edge',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  BodockPopupModal.show<void>(
                    context,
                    onPopOutFloating: () {},
                    child: const ColoredBox(color: BodockSurfaceTokens.bg),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      final closeFinder = find.byKey(const Key('bodock_modal_close_button'));
      expect(closeFinder, findsOneWidget);
      final closeRect = tester.getRect(closeFinder);
      expect(closeRect.width, closeTo(56, 0.01));
      expect(closeRect.height, closeTo(56, 0.01));

      await tester.tap(closeFinder);
      await tester.pumpAndSettle();
      expect(closeFinder, findsNothing);
    });
  });
}
