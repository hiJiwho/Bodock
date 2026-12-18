import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockStoreView third-party install dialog null-safety tests', () {
    testWidgets(
      'opens third-party install dialog without error when MaterialLocalizations is absent (WidgetsApp host)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final manager = BodockModuleManager();

        await tester.pumpWidget(
          WidgetsApp(
            color: const Color(0xFF10141A),
            pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) {
              return PageRouteBuilder<T>(
                settings: settings,
                pageBuilder: (context, _, _) => builder(context),
              );
            },
            home: Builder(
              builder: (hostCtx) {
                expect(
                  Localizations.of<MaterialLocalizations>(
                    hostCtx,
                    MaterialLocalizations,
                  ),
                  isNull,
                );
                return BodockStoreView(manager: manager);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final thirdPartyBtn = find.text('서드파티 설치');
        expect(thirdPartyBtn, findsOneWidget);

        await tester.tap(thirdPartyBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('서드파티 모듈 설치'), findsOneWidget);
        expect(find.text('URL 설치'), findsOneWidget);
        expect(find.text('로컬 .BDM / .zip 파일'), findsOneWidget);
        expect(find.text('로컬 개발 서버 예시'), findsOneWidget);

        // Verify the dialog TextField renders and accepts input without
        // missing-MaterialLocalizations errors inside the dialog route.
        final dialogField = find.descendant(
          of: find.byType(Dialog).evaluate().isNotEmpty
              ? find.byType(Dialog)
              : find.byType(SafeArea),
          matching: find.byType(TextField),
        );
        expect(dialogField, findsOneWidget);
        await tester.enterText(dialogField, 'https://example.com/manifest.json');
        await tester.pump();
        expect(tester.takeException(), isNull);

        // Switch mode chip to local file and verify chips/labels update cleanly.
        await tester.tap(find.text('로컬 .BDM / .zip 파일'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('예시 경로 채우기'), findsOneWidget);
        expect(find.text('다운로드 폴더 예시'), findsOneWidget);

        // Close dialog via cancel button.
        await tester.tap(find.text('취소'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('서드파티 모듈 설치'), findsNothing);
      },
    );

    testWidgets(
      'opens third-party install dialog cleanly in a standard MaterialApp context',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final manager = BodockModuleManager();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockStoreView(manager: manager),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('서드파티 설치'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('서드파티 모듈 설치'), findsOneWidget);
        expect(find.text('URL 설치'), findsOneWidget);
        expect(find.text('로컬 .BDM / .zip 파일'), findsOneWidget);
        expect(find.text('로컬 개발 서버 예시'), findsOneWidget);

        // Tap sample URL chip and verify input is populated.
        await tester.tap(find.text('로컬 개발 서버 예시'));
        await tester.pumpAndSettle();
        expect(
          find.text('http://127.0.0.1:8787/manifest.json'),
          findsOneWidget,
        );

        // Close dialog.
        await tester.tap(find.text('취소'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('서드파티 모듈 설치'), findsNothing);
      },
    );
  });
}
