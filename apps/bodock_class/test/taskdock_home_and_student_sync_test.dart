import 'package:bodock_class/features/student/student_home.dart';
import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('StudentHome & TaskDock summary widget real-time RTDB sync', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets(
      'StudentHome reflects teacher RTDB task updates in real time and toggles completion back to RTDB',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final sharedRtdb = <String, dynamic>{};
        final manager = BodockModuleManager();
        await tester.runAsync(() async {
          await manager.saveOobeProfile(
            role: 'student',
            schoolName: '양동중학교',
            schoolId: 'YANGDONG_MS',
            grade: 2,
            classNo: 3,
          );
        });
        addTearDown(manager.dispose);

        manager.syscalls.registerService('sys-rtdb', (method, params) async {
          const path = 'class_tasks/yangdong_ms/2-3';
          if (method == 'getClassTasks') {
            return <String, dynamic>{
              'ok': true,
              'status': 200,
              'path': path,
              'data': sharedRtdb[path],
            };
          }
          if (method == 'setClassTasks') {
            sharedRtdb[path] = BodockClassTaskSync.buildRtdbPayload(
              schoolCode: 'yangdong_ms',
              classId: '2-3',
              items: BodockClassTaskSync.parseItems(params['items']),
              tombstones:
                  BodockClassTaskSync.parseTombstones(params['tombstones']),
              updatedBy: (params['updatedBy'] ?? 'student').toString(),
              nowMs: (params['updatedAt'] as num?)?.toInt(),
            );
            return const <String, dynamic>{'ok': true, 'status': 200};
          }
          return const <String, dynamic>{'ok': true, 'status': 200};
        });

        await tester.pumpWidget(
          MaterialApp(
            home: StudentHome(
              manager: manager,
              onOpenStore: () {},
              onOpenSettings: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(const Key('student_home_taskdock_card')), findsOneWidget);
        expect(find.text('등록된 학급 할 일이 없습니다.'), findsOneWidget);

        // Simulate real-time teacher RTDB push arriving at student manager.
        await manager.ingestClassroomTasksSnapshot({
          'schoolCode': 'yangdong_ms',
          'classId': '2-3',
          'updatedAt': DateTime(2026, 12, 21, 9, 0).millisecondsSinceEpoch,
          'items': {
            'task-home-1': {
              'id': 'task-home-1',
              'subject': '수학',
              'title': '교사가 등록한 함수 과제',
              'dday': 'D-2',
              'priority': '높음',
              'done': false,
              'updatedAt': DateTime(2026, 12, 21, 9, 0).millisecondsSinceEpoch,
            },
          },
        });
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('교사가 등록한 함수 과제'), findsOneWidget);
        expect(find.text('1건 진행 중'), findsOneWidget);

        // Reverse direction: Student taps task in StudentHome to complete it -> pushes to RTDB.
        await tester.tap(find.byKey(const Key('student_home_task_task-home-1')));
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.text('할 일 없음'), findsOneWidget);
        final written =
            sharedRtdb['class_tasks/yangdong_ms/2-3'] as Map<String, dynamic>?;
        expect(written, isNotNull);
        final writtenItem =
            (written!['items'] as Map)['task-home-1'] as Map<String, dynamic>;
        expect(writtenItem['done'], isTrue);
      },
    );

    testWidgets(
      'TaskDock home summary widget (widget://bodock_assessment_list) updates live on classroom RTDB changes',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manager = BodockModuleManager();
        await tester.runAsync(() async {
          await manager.saveOobeProfile(
            role: 'class',
            schoolName: '양동중학교',
            schoolId: 'YANGDONG_MS',
            grade: 2,
            classNo: 3,
          );
        });
        addTearDown(manager.dispose);

        manager.syscalls.registerService('sys-rtdb', (method, params) async {
          if (method == 'getClassTasks') {
            return const <String, dynamic>{'ok': true, 'data': null};
          }
          return const <String, dynamic>{'ok': true};
        });

        const item = LauncherItem(
          id: 4201,
          title: 'TaskDock · 수행평가',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          url: 'widget://bodock_assessment_list',
          packageName: 'bodock.module.mod-assessment',
          spanX: 3,
          spanY: 2,
          colorValue: 0xFF6366F1,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 220,
                child: WebWidgetCard(
                  item: item,
                  settings: const LauncherVisualSettings(),
                  isResizing: false,
                  onOpen: () {},
                  onSecondaryTap: null,
                  onResizeDelta: (_, _) {},
                  onExitResize: () {},
                  manager: manager,
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 150));

        // Defect 1: Empty state must NOT show 3 hardcoded sample tasks.
        expect(
          find.byKey(const Key('bodock_assessment_widget_empty_state')),
          findsOneWidget,
        );
        expect(find.text('등록된 수행평가 · 과제가 없습니다'), findsOneWidget);
        expect(find.text('함수 단원 수행평가'), findsNothing);
        expect(find.text('리스닝 구술 평가'), findsNothing);
        expect(find.text('실험 보고서 제출'), findsNothing);

        // Real-time update arrives from teacher via RTDB snapshot.
        await manager.ingestClassroomTasksSnapshot({
          'schoolCode': 'yangdong_ms',
          'classId': '2-3',
          'updatedAt': DateTime(2026, 12, 21, 9, 0).millisecondsSinceEpoch,
          'items': {
            'task-widget-1': {
              'id': 'task-widget-1',
              'subject': '영어',
              'title': '요약 위젯 실시간 반영 테스트',
              'dday': 'D-1',
              'priority': '높음',
              'done': false,
              'updatedAt': DateTime(2026, 12, 21, 9, 0).millisecondsSinceEpoch,
            },
          },
        });
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.text('요약 위젯 실시간 반영 테스트'), findsOneWidget);
        expect(find.text('함수 단원 수행평가'), findsNothing);
      },
    );

    testWidgets(
      'Cross-window TaskDock popup save updates board widget via reloadClassroomTasksFromStorage',
      (tester) async {
        final boardManager = BodockModuleManager();
        final popupManager = BodockModuleManager();
        addTearDown(boardManager.dispose);
        addTearDown(popupManager.dispose);

        const item = LauncherItem(
          id: 4202,
          title: 'TaskDock · 수행평가',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          url: 'widget://bodock_assessment_list',
          packageName: 'bodock.module.mod-assessment',
          spanX: 3,
          spanY: 2,
          colorValue: 0xFF6366F1,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 340,
                height: 220,
                child: WebWidgetCard(
                  item: item,
                  settings: const LauncherVisualSettings(),
                  isResizing: false,
                  onOpen: () {},
                  onSecondaryTap: null,
                  onResizeDelta: (_, _) {},
                  onExitResize: () {},
                  manager: boardManager,
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.text('등록된 수행평가 · 과제가 없습니다'), findsOneWidget);

        // Popup adds a task (local KV write)
        await popupManager.saveClassroomTasks([
          {
            'id': 'math-calc-1',
            'subject': '수학',
            'title': '미적분 단원 평가',
            'dday': 'D-2',
            'done': false,
          },
        ]);

        // Board reloads from shared storage on cross-tab event / popup close
        await boardManager.reloadClassroomTasksFromStorage(syncRemote: false);
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.text('미적분 단원 평가'), findsOneWidget);
        expect(find.text('함수 단원 수행평가'), findsNothing);
      },
    );
  });
}
