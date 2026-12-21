import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:boteach/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'bodock_school_id': 'demo',
      'bodock_school_name': '보디스트고',
    });
  });

  test('parseBoteachModuleArg parses --module and boteach:// deep links', () {
    expect(parseBoteachModuleArg(['--module=meal-call']), 'meal-call');
    expect(parseBoteachModuleArg(['--module', 'otp-passkey']), 'otp-passkey');
    expect(parseBoteachModuleArg(['boteach://class-msg']), 'class-msg');
    expect(parseBoteachModuleArg(['boteach://msgdock']), 'class-msg');
    expect(
      parseBoteachModuleArg(['boteach://module/drive-manager']),
      'cloud',
    );
    expect(
      parseBoteachModuleArg(['boteach://module/cloud']),
      'cloud',
    );
    expect(
      parseBoteachModuleArg(['boteach://open/assessment?mode=teacher']),
      'assessment',
    );
    expect(
      parseBoteachModuleArg(['boteach://launch?module=pc-sync']),
      'pc-sync',
    );
    expect(parseBoteachModuleArg(['--unrelated']), isNull);
  });

  testWidgets(
    'Bo-teach renders 38:62 modular teacher hub, issues OTP, switches modules, and opens All Modules & Store',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const BoteachApp());
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Bo-teach'), findsOneWidget);
      expect(find.text('CloudDock 6자리 Stegano OTP'), findsOneWidget);
      expect(find.text('고정 모듈 독 (7)'), findsOneWidget);
      expect(find.byType(BodockModuleView), findsOneWidget);

      // Issue 60s OTP
      await tester.tap(find.text('60초 OTP 발급'));
      await tester.pump();
      expect(find.text('60s'), findsOneWidget);

      // Switch to All Modules grid (shows teacher-specific + shared modules)
      await tester.tap(find.text('전체 모듈').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('교사 전용'), findsWidgets);
      expect(find.text('공통 모듈'), findsWidgets);
      await tester.tap(find.text('공통 모듈').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.descendant(
          of: find.byType(GridView),
          matching: find.text('CloudDock'),
        ),
        findsOneWidget,
      );

      // Switch to Module Store (BodockStoreView)
      await tester.tap(find.text('모듈 스토어').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(BodockStoreView), findsOneWidget);
    },
  );

  testWidgets(
    'Bo-teach launches directly into target module via initialModuleId',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const BoteachApp(initialModuleId: 'meal-call'));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(BodockModuleView), findsOneWidget);
      expect(find.text('급식 호출'), findsWidgets);
    },
  );
}
