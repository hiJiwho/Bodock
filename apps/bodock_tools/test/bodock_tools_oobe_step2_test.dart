import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Track T-3: bodock_tools OOBE STEP 2 shows school guidance & skip button when teacher is signed in without school',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      SharedPreferences.setMockInitialValues(<String, Object>{});

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      await tester.runAsync(() => manager.saveOobeProfile(
        role: 'teacher',
        schoolId: '',
        teacherEmail: 'hi.project2024@gmail.com',
        teacherName: 'project 2024',
      ));

      await tester.pumpWidget(
        MaterialApp(
          home: BodockOobeFallback(
            manager: manager,
            presetId: 'teacher',
            title: 'Bo-dock Tools',
            onReady: () {},
            skipRemoteBootstrap: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final step1Next = find.text('교사 모드로 계속');
      expect(step1Next, findsOneWidget);
      await tester.ensureVisible(step1Next);
      await tester.tap(step1Next);
      await tester.pumpAndSettle();

      final step2Next = find.byKey(const Key('oobe-step2-next-btn'));
      expect(step2Next, findsOneWidget);

      await tester.ensureVisible(step2Next);
      await tester.tap(step2Next);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(
        find.byKey(const Key('oobe-step2-school-error-banner')),
        findsOneWidget,
      );
      final skipBtn = find.byKey(const Key('oobe-step2-skip-school-btn'));
      expect(skipBtn, findsOneWidget);

      await tester.ensureVisible(skipBtn);
      await tester.tap(skipBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('oobe-step2-next-btn')), findsNothing);
      expect(find.textContaining('STEP 3'), findsOneWidget);
    },
  );
}
