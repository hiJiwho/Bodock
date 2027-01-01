import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'OOBE school-name hint stays fully visible at mobile and desktop widths',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      for (final width in <double>[320, 360, 390, 1280]) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        tester.view.physicalSize = Size(width, 1000);
        final manager = BodockModuleManager();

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

        final continueButton = find.text('교사 모드로 계속');
        await tester.ensureVisible(continueButton);
        await tester.tap(continueButton);
        await tester.pumpAndSettle();

        final hintFinder = find.text('예: 양동중학교');
        expect(hintFinder, findsOneWidget, reason: 'viewport width: $width');
        final hint = tester.renderObject<RenderParagraph>(hintFinder);
        expect(
          hint.didExceedMaxLines,
          isFalse,
          reason: 'school-name hint is clipped at viewport width $width',
        );
        expect(
          tester.takeException(),
          isNull,
          reason: 'unexpected layout overflow at viewport width $width',
        );

        await tester.pumpWidget(const SizedBox.shrink());
        manager.dispose();
      }
    },
  );
}
