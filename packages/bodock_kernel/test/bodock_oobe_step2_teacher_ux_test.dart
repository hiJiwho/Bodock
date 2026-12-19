import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
      'Teacher OOBE STEP2 shows visible auth error banner + login button on Next when logged out, and Prev always returns to STEP1 preserving teacher role',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: BodockOobeFallback(
          manager: manager,
          presetId: 'teacher',
          title: 'Bo-dock',
          onReady: () {},
          skipRemoteBootstrap: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // STEP 1: Role selection — teacher role is pre-selected from presetId.
    expect(find.textContaining('STEP 1 / 3'), findsOneWidget);
    expect(find.text('교사 (Teacher)'), findsOneWidget);

    // Proceed to STEP 2 (School Registration).
    final step1Next = find.text('교사 모드로 계속');
    await tester.ensureVisible(step1Next);
    await tester.tap(step1Next);
    await tester.pumpAndSettle();

    expect(find.textContaining('STEP 2 / 3'), findsOneWidget);
    expect(find.byKey(const Key('oobe-step2-teacher-auth-banner')), findsNothing);

    // Tap '다음: 역할별 모듈 선택' without Google login.
    final step2Next = find.byKey(const Key('oobe-step2-next-btn'));
    await tester.ensureVisible(step2Next);
    await tester.tap(step2Next);
    await tester.pumpAndSettle();

    // Must remain on STEP 2 and show visible inline error banner + login button + SnackBar.
    expect(find.textContaining('STEP 2 / 3'), findsOneWidget);
    expect(
      find.byKey(const Key('oobe-step2-teacher-auth-banner')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('oobe-step2-banner-login-btn')),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsOneWidget);

    // Tap '이전' button — must return to STEP 1 and preserve teacher role.
    final step2Prev = find.byKey(const Key('oobe-step2-prev-btn'));
    await tester.ensureVisible(step2Prev);
    await tester.tap(step2Prev);
    await tester.pumpAndSettle();

    expect(find.textContaining('STEP 1 / 3'), findsOneWidget);

    // Re-entering STEP 2 confirms teacher role was preserved (button still says 교사 모드로 계속).
    final step1NextAgain = find.text('교사 모드로 계속');
    await tester.ensureVisible(step1NextAgain);
    await tester.tap(step1NextAgain);
    await tester.pumpAndSettle();
    expect(find.textContaining('교사 모드'), findsWidgets);
  });
}
