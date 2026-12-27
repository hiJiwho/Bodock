// BDK-R52-08 regression canon.
// Draft: Track 6 `R52_EXTRA_TEST_NOTES.md` §2.2 (never executed without an SDK).
// Verified with Flutter 3.50.4 / Dart 3.14.4 on hiJiwho/Bodock main@50d803c5 in Track 43 (2/2 PASS).
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:io';

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/apps/bodock_class/lib').existsSync() &&
        Directory('${dir.path}/packages/bodock_kernel/lib').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate Bodock repo root from ${Directory.current.path}');
}

const _kTaskWidgetItem = LauncherItem(
  id: 5201,
  title: 'TaskDock · 수행평가',
  itemType: AospFavorites.itemTypeCustomAppWidget,
  url: 'widget://bodock_assessment_list',
  packageName: 'bodock.module.mod-assessment',
  spanX: 3,
  spanY: 2,
  colorValue: 0xFF6366F1,
);

Map<String, dynamic> _taskPayload({
  required String schoolCode,
  required String classId,
  required String id,
  required String title,
}) =>
    <String, dynamic>{
      'schoolCode': schoolCode,
      'classId': classId,
      'updatedAt': DateTime(2026, 12, 27, 10, 0).millisecondsSinceEpoch,
      'items': {
        id: {
          'id': id,
          'subject': '수학',
          'title': title,
          'dday': 'D-2',
          'priority': '높음',
          'done': false,
          'updatedAt': DateTime(2026, 12, 27, 10, 0).millisecondsSinceEpoch,
        },
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();
  String read(String rel) => File('${repoRoot.path}/$rel').readAsStringSync();

  group('BDK-R52-08 _BodockAssessmentListBodyState._loadItems generation guard', () {
    final src =
        read('apps/bodock_class/lib/widgets/web_widget_card.dart');

    test('_loadItems takes a sequence token and guards both setState paths', () {
      final start = src.indexOf('class _BodockAssessmentListBodyState');
      final end = src.indexOf('class _BodockTeacherTimetableBody', start);
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final body = src.substring(start, end);
      expect(body, contains('int _loadSeq = 0;'));
      expect(body, contains('final seq = ++_loadSeq;'));
      expect(body, contains('if (!mounted || seq != _loadSeq) return;'));
      expect(body, contains('if (mounted && seq == _loadSeq) {'));
    });

    testWidgets(
      'late response from the previous manager does not overwrite the new manager list',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues(<String, Object>{});

        final oldGate = Completer<void>();
        final oldManager = BodockModuleManager();
        final newManager = BodockModuleManager();
        addTearDown(oldManager.dispose);
        addTearDown(newManager.dispose);

        await tester.runAsync(() async {
          await oldManager.saveOobeProfile(
            role: 'class',
            schoolName: '양동중학교',
            schoolId: 'YANGDONG_MS',
            grade: 2,
            classNo: 3,
          );
          await newManager.saveOobeProfile(
            role: 'class',
            schoolName: '양동중학교',
            schoolId: 'YANGDONG_MS',
            grade: 2,
            classNo: 4,
          );
        });

        oldManager.syscalls.registerService('sys-rtdb', (method, params) async {
          if (method == 'getClassTasks') {
            await oldGate.future;
            return <String, dynamic>{
              'ok': true,
              'data': _taskPayload(
                schoolCode: 'yangdong_ms',
                classId: '2-3',
                id: 'old-class-task',
                title: '이전 학급 과제',
              ),
            };
          }
          return const <String, dynamic>{'ok': true};
        });
        newManager.syscalls.registerService('sys-rtdb', (method, params) async {
          if (method == 'getClassTasks') {
            return <String, dynamic>{
              'ok': true,
              'data': _taskPayload(
                schoolCode: 'yangdong_ms',
                classId: '2-4',
                id: 'new-class-task',
                title: '새 학급 과제',
              ),
            };
          }
          return const <String, dynamic>{'ok': true};
        });

        Widget build(BodockModuleManager manager) => MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 400,
                  height: 300,
                  child: WebWidgetCard(
                    item: _kTaskWidgetItem,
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
            );

        await tester.pumpWidget(build(oldManager));
        await tester.pump(const Duration(milliseconds: 100));

        // Manager swap: didUpdateWidget resets _lastTasksVersion and reloads.
        await tester.pumpWidget(build(newManager));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('새 학급 과제'), findsOneWidget);

        // The stale old-manager response now arrives late — it must be ignored.
        oldGate.complete();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('새 학급 과제'), findsOneWidget);
        expect(find.text('이전 학급 과제'), findsNothing);
      },
    );
  });
}
