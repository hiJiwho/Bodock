import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('TaskDock D-Day auto-calculation and imminence sorting', () {
    test('computes D-N, D-Day, and overdue D+n dynamically against today', () {
      final today = DateTime(2026, 12, 19, 10, 0);

      final future = BodockTaskQuickParser.computeDdayForItem(
        {'title': '수학 수행평가', 'dueDate': '2026-12-22', 'dday': 'D-99'},
        now: today,
      );
      expect(future.label, 'D-3');
      expect(future.daysDiff, 3);
      expect(future.isOverdue, isFalse);

      final exact = BodockTaskQuickParser.computeDdayForItem(
        {'title': '영어 발표', 'dueDate': '2026-12-19', 'dday': 'D-5'},
        now: today,
      );
      expect(exact.label, 'D-Day');
      expect(exact.daysDiff, 0);
      expect(exact.isToday, isTrue);
      expect(exact.isOverdue, isFalse);

      final overdue = BodockTaskQuickParser.computeDdayForItem(
        {'title': '과학 보고서', 'dueDate': '2026-12-17', 'dday': 'D-1'},
        now: today,
      );
      expect(overdue.label, 'D+2');
      expect(overdue.daysDiff, -2);
      expect(overdue.isOverdue, isTrue);

      // Legacy date string stored directly in dday field
      final legacyDate = BodockTaskQuickParser.computeDdayForItem(
        {'title': '역사 과제', 'dday': '2026-12-15'},
        now: today,
      );
      expect(legacyDate.label, 'D+4');
      expect(legacyDate.isOverdue, isTrue);

      // Legacy D-N string anchored by createdAt rolls over cleanly
      final legacyCreated = BodockTaskQuickParser.computeDdayForItem(
        {'title': '국어 독후감', 'dday': 'D-2', 'createdAt': '2026-12-15'},
        now: today,
      );
      expect(legacyCreated.label, 'D+2');
      expect(legacyCreated.isOverdue, isTrue);

      // No date entered -> no D-day
      final noDate = BodockTaskQuickParser.computeDdayForItem(
        {'title': '준비물 챙기기', 'dday': ''},
        now: today,
      );
      expect(noDate.label, isEmpty);
      expect(noDate.daysDiff, isNull);
    });

    testWidgets(
      'recalculates stored dueDates as D+n / D-Day / D-N and sorts by imminence while keeping undated tasks D-day free',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1100);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        await tester.runAsync(() async {
          await manager.syscalls.kvSet('mod-assessment', 'items', [
            {
              'id': 't-nodate',
              'subject': '공통',
              'title': '기한 없는 메모',
              'dday': '',
              'priority': '보통',
              'done': false,
            },
            {
              'id': 't-future',
              'subject': '수학',
              'title': '기말 보고서',
              'dday': 'D-10',
              'dueDate': '2026-12-22',
              'priority': '보통',
              'done': false,
            },
            {
              'id': 't-today',
              'subject': '영어',
              'title': '오늘 스피치',
              'dday': 'D-3',
              'dueDate': '2026-12-19',
              'priority': '보통',
              'done': false,
            },
            {
              'id': 't-past',
              'subject': '과학',
              'title': '지난 실험 제출',
              'dday': 'D-1',
              'dueDate': '2026-12-17',
              'priority': '높음',
              'done': false,
            },
          ]);
        });

        const taskManifest = BodockModuleManifest(
          id: 'taskdock',
          name: 'TaskDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: taskManifest,
                initialParams: const {'nowIso': '2026-12-19T10:00:00'},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Live recalculated labels
        expect(find.text('D+2'), findsOneWidget);
        expect(find.text('D-Day'), findsOneWidget);
        expect(find.text('D-3'), findsOneWidget);
        expect(find.text('D-10'), findsNothing);

        // Verify imminence sort order: overdue (D+2) -> today (D-Day) -> future (D-3) -> undated
        final pastY = tester.getTopLeft(find.text('지난 실험 제출')).dy;
        final todayY = tester.getTopLeft(find.text('오늘 스피치')).dy;
        final futureY = tester.getTopLeft(find.text('기말 보고서')).dy;
        final noDateY = tester.getTopLeft(find.text('기한 없는 메모')).dy;

        expect(pastY, lessThan(todayY));
        expect(todayY, lessThan(futureY));
        expect(futureY, lessThan(noDateY));

        // Add a new task for tomorrow (2026-12-20) -> should show D-1 and sort between D-Day and D-3
        await tester.enterText(
          find.byKey(const Key('bodock_assessment_title_input')),
          '내일 역사 요약',
        );
        await tester.tap(find.text('추가'));
        await tester.pumpAndSettle();

        expect(find.text('D-1'), findsOneWidget);
        final tomorrowY = tester.getTopLeft(find.text('요약')).dy;
        final todayY2 = tester.getTopLeft(find.text('오늘 스피치')).dy;
        final futureY2 = tester.getTopLeft(find.text('기말 보고서')).dy;
        expect(todayY2, lessThan(tomorrowY));
        expect(tomorrowY, lessThan(futureY2));

        // Verify stored item persisted dueDate as YYYY-MM-DD
        final saved = await tester.runAsync(
          () => manager.syscalls.kvGet('mod-assessment', 'items'),
        );
        expect(saved, isA<List>());
        final added = (saved as List)
            .whereType<Map>()
            .firstWhere((e) => e['title'] == '요약');
        expect(added['dueDate'], '2026-12-20');
      },
    );
  });
}
