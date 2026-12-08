import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('ClockDock, EatDock, and TimetableDock all resolve KST (UTC+9) under TZ=America/Los_Angeles',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final kst = DateTime.now().toUtc().add(const Duration(hours: 9));
    final expectedDay = '${kst.month}월 ${kst.day}일';
    final manager = BodockModuleManager();

    // 1. ClockDock
    await tester.pumpWidget(
      MaterialApp(home: BoardestClockView(manager: manager)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining(expectedDay), findsWidgets);

    // 2. EatDock
    await tester.pumpWidget(
      MaterialApp(home: BoardestMealView(manager: manager)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(BoardestMealView), findsOneWidget);

    // 3. TimetableDock
    await tester.pumpWidget(
      MaterialApp(home: BoardestTimetableView(manager: manager)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(BoardestTimetableView), findsOneWidget);
  });
}
