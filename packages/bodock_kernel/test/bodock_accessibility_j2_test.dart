import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Track J-2 Kernel Accessibility', () {
    testWidgets(
      'BodockCustomTitleBar exposes Semantics button labels and activates cleanly',
      (tester) async {
        final handle = tester.ensureSemantics();
        var closed = false;
        var maximized = false;
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: bodockThemeData(),
              home: Scaffold(
                body: BodockCustomTitleBar(
                  title: 'ClockDock',
                  subtitle: '시계',
                  isMaximized: false,
                  onToggleMaximize: () => maximized = true,
                  onClose: () => closed = true,
                ),
              ),
            ),
          );
          await tester.pump();

          expect(find.bySemanticsLabel(RegExp('최대화')), findsWidgets);
          expect(find.bySemanticsLabel(RegExp('닫기')), findsWidgets);

          await tester.tap(find.byKey(const Key('bodock_titlebar_maximize')));
          await tester.pump();
          expect(maximized, isTrue);

          await tester.tap(find.byKey(const Key('bodock_titlebar_close')));
          await tester.pump();
          expect(closed, isTrue);
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'bodockThemeData & motion helpers respect highContrast, boldText, and disableAnimations',
      (tester) async {
        late Duration normalDur;
        late Duration reducedDur;
        late AnimationStyle? normalStyle;
        late AnimationStyle? reducedStyle;

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: false),
            child: Builder(
              builder: (context) {
                normalDur = bodockMotionDuration(
                  context,
                  const Duration(milliseconds: 200),
                );
                normalStyle = bodockSheetAnimationStyle(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(normalDur, const Duration(milliseconds: 200));
        expect(normalStyle, isNull);

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Builder(
              builder: (context) {
                reducedDur = bodockMotionDuration(
                  context,
                  const Duration(milliseconds: 200),
                );
                reducedStyle = bodockSheetAnimationStyle(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(reducedDur, Duration.zero);
        expect(reducedStyle, equals(AnimationStyle.noAnimation));

        final baseTheme = bodockThemeData();
        final hcTheme = bodockThemeData(highContrast: true, boldText: true);
        expect(hcTheme.dividerColor, isNot(equals(baseTheme.dividerColor)));
        expect(hcTheme.colorScheme.outline, equals(BodockColors.textSecondary));
      },
    );
  });
}
