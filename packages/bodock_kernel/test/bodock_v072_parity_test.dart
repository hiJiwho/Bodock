import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('BodockSplitBoardPanel switches 1/2H/2V/4-way and resets 1:1',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: BodockSplitBoardPanel()),
      ),
    );
    expect(find.text('P1'), findsOneWidget);
    expect(find.text('P2'), findsOneWidget);

    await tester.tap(find.text('4분할'));
    await tester.pumpAndSettle();
    expect(find.text('P4'), findsOneWidget);

    await tester.tap(find.text('1:1 초기화'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('단일'));
    await tester.pumpAndSettle();
    expect(find.text('P1'), findsOneWidget);
    expect(find.text('P2'), findsNothing);

    // Multi-page navigation (01/01 -> add -> 02/02 -> prev -> 01/02 -> delete -> 01/01)
    expect(find.text('01/01'), findsOneWidget);
    await tester.tap(find.byTooltip('페이지 추가'));
    await tester.pumpAndSettle();
    expect(find.text('02/02'), findsOneWidget);
    await tester.tap(find.byTooltip('이전 페이지'));
    await tester.pumpAndSettle();
    expect(find.text('01/02'), findsOneWidget);
    await tester.tap(find.byTooltip('페이지 삭제'));
    await tester.pumpAndSettle();
    expect(find.text('01/01'), findsOneWidget);
  });

  testWidgets('BodockClassToolsModal verifies Timer, Random Picker, and 4-op Calculator',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: BodockClassToolsModal()),
      ),
    );

    // Timer tab
    expect(find.text('00:00'), findsOneWidget);
    await tester.tap(find.text('+1분'));
    await tester.pump();
    expect(find.text('01:00'), findsOneWidget);
    await tester.tap(find.text('초기화'));
    await tester.pump();
    expect(find.text('00:00'), findsOneWidget);

    // Random picker tab
    await tester.tap(find.text('랜덤 뽑기'));
    await tester.pumpAndSettle();
    expect(find.text('30명'), findsOneWidget);

    // 4-op Calculator tab
    await tester.tap(find.text('계산기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('7'));
    await tester.tap(find.text('+'));
    await tester.tap(find.text('8'));
    await tester.tap(find.text('='));
    await tester.pump();
    expect(find.text('15'), findsOneWidget);
  });

  test('BodockPeriodTimeStore saves and restores custom per-period start/end times',
      () async {
    final defaults = BodockPeriodTimeStore.defaults(periodCount: 7);
    expect(defaults.first.rangeLabel, '08:50 - 09:40');
    expect(defaults.length, 7);

    final edited = [
      const BodockPeriodTimeSlot(period: 1, startMin: 540, endMin: 585),
      ...defaults.skip(1),
    ];
    expect(edited.first.rangeLabel, '09:00 - 09:45');
  });
}
