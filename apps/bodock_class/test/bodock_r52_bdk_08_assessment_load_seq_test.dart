@Timeout(Duration(seconds: 60))
library;

// BDK-R52-08 regression suite — `_BodockAssessmentListBodyState._loadItems`
// generation token (`_loadSeq`) discards a late response from a previous
// manager.
//
// Target repo path: apps/bodock_class/test/bodock_r52_bdk_08_assessment_load_seq_test.dart
// Applied-patch baseline: bodock_r52_all_in_one.patch on hiJiwho/Bodock main@291e454d
//
// NOTE (2026-12-27): drafted without a Dart/Flutter SDK in the authoring
// environment. Static checks (bracket balance, symbol/import resolution,
// forbidden patterns) are recorded in static_check_output.txt. The suite has
// NOT been executed yet — PR CI `flutter test` is required. All widget pumps
// are bounded `tester.pump(Duration)` calls; pumpAndSettle is never used.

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
  throw StateError(
      'Could not locate Bodock repo root from ${Directory.current.path}');
}

LauncherItem _taskWidgetItem() => const LauncherItem(
      id: 5201,
      title: 'TaskDock · 수행평가',
      itemType: AospFavorites.itemTypeCustomAppWidget,
      url: 'widget://bodock_assessment_list',
      packageName: 'bodock.module.mod-assessment',
      spanX: 3,
      spanY: 2,
      colorValue: 0xFF6366F1,
    );

Map<String, dynamic> _classTaskSnapshot({
  required String schoolCode,
  required String classId,
  required String id,
  required String title,
  required int updatedAtMs,
}) =>
    <String, dynamic>{
      'schoolCode': schoolCode,
      'classId': classId,
      'updatedAt': updatedAtMs,
      'items': <String, dynamic>{
        id: <String, dynamic>{
          'id': id,
          'subject': '수학',
          'title': title,
          'dday': 'D-2',
          'priority': '높음',
          'done': false,
          'updatedAt': updatedAtMs,
        },
      },
    };

Future<void> _pumpBounded(
  WidgetTester tester, {
  int ticks = 8,
  int stepMs = 50,
}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(Duration(milliseconds: stepMs));
  }
}

Widget _wrapTaskCard(BodockModuleManager? manager) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 300,
          child: WebWidgetCard(
            item: _taskWidgetItem(),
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

Future<void> _configureClassProfile(
  WidgetTester tester,
  BodockModuleManager manager, {
  required int classNo,
}) async {
  await tester.runAsync(() async {
    await manager.saveOobeProfile(
      role: 'class',
      schoolName: '양동중학교',
      schoolId: 'YANGDONG_MS',
      grade: 2,
      classNo: classNo,
    );
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();
  String read(String rel) => File('${repoRoot.path}/$rel').readAsStringSync();

  const webWidgetCardRel = 'apps/bodock_class/lib/widgets/web_widget_card.dart';

  group('BDK-R52-08 _BodockAssessmentListBodyState._loadSeq source contract', () {
    final src = read(webWidgetCardRel);

    String stateClassSource() {
      final start = src.indexOf('class _BodockAssessmentListBodyState');
      expect(start, greaterThanOrEqualTo(0),
          reason: 'missing _BodockAssessmentListBodyState');
      final end =
          src.indexOf('class _BodockTeacherTimetableBody', start);
      expect(end, greaterThan(start));
      return src.substring(start, end);
    }

    test('_loadItems takes a new sequence token before any early return', () {
      final state = stateClassSource();
      expect(state, contains('int _loadSeq = 0;'));

      final loadStart = state.indexOf('Future<void> _loadItems() async {');
      expect(loadStart, greaterThanOrEqualTo(0));
      final loadEnd = state.indexOf('@override', loadStart);
      expect(loadEnd, greaterThan(loadStart));
      final loadBody = state.substring(loadStart, loadEnd);

      final tokenIdx = loadBody.indexOf('final seq = ++_loadSeq;');
      final nullManagerIdx = loadBody.indexOf('if (m == null) return;');
      expect(tokenIdx, greaterThanOrEqualTo(0));
      expect(
        nullManagerIdx,
        greaterThan(tokenIdx),
        reason: 'token must be bumped even when manager is null',
      );

      final awaitIdx = loadBody.indexOf(
        'final loaded = await m.loadClassroomTasks(syncRemote: true);',
      );
      final staleGuardIdx =
          loadBody.indexOf('if (!mounted || seq != _loadSeq) return;');
      final applyIdx = loadBody.indexOf('_items = loaded;');
      expect(awaitIdx, greaterThanOrEqualTo(0));
      expect(staleGuardIdx, greaterThan(awaitIdx));
      expect(
        staleGuardIdx,
        lessThan(applyIdx),
        reason: 'stale responses must return before setState applies items',
      );

      final catchIdx = loadBody.indexOf('} catch (e) {');
      expect(catchIdx, greaterThan(applyIdx));
      final catchBody = loadBody.substring(catchIdx);
      expect(catchBody, contains('BodockErrorSanitizer.sanitize(e)'));
      expect(catchBody, contains('수행평가 · 과제를 불러오지 못했습니다.'));
      final catchGuardIdx =
          catchBody.indexOf('if (mounted && seq == _loadSeq) {');
      expect(catchGuardIdx, greaterThanOrEqualTo(0));
      expect(catchGuardIdx, lessThan(catchBody.indexOf('_loadError = ')));

      expect(loadBody, isNot(contains('if (!mounted) return;')));
      expect(loadBody, isNot(contains('if (mounted) {')));
    });

    test('manager swap still resets _lastTasksVersion and reloads in didUpdateWidget',
        () {
      final state = stateClassSource();
      final didUpdateStart = state.indexOf(
        'void didUpdateWidget(covariant _BodockAssessmentListBody oldWidget) {',
      );
      expect(didUpdateStart, greaterThanOrEqualTo(0));
      final didUpdateEnd = state.indexOf('@override', didUpdateStart);
      expect(didUpdateEnd, greaterThan(didUpdateStart));
      final didUpdate = state.substring(didUpdateStart, didUpdateEnd);
      expect(didUpdate, contains('if (oldWidget.manager != widget.manager) {'));
      expect(didUpdate, contains('oldWidget.manager?.removeListener(_onManagerChanged);'));
      expect(didUpdate, contains('widget.manager?.addListener(_onManagerChanged);'));
      expect(didUpdate, contains('_lastTasksVersion = -1;'));
      final resetIdx = didUpdate.indexOf('_lastTasksVersion = -1;');
      expect(didUpdate.indexOf('_loadItems();'), greaterThan(resetIdx));
    });
  });

  group('BDK-R52-08 late response from a previous manager is discarded', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets('stale old-manager response does not overwrite the new manager list',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final oldGate = Completer<void>();
      final oldManager = BodockModuleManager();
      final newManager = BodockModuleManager();
      addTearDown(oldManager.dispose);
      addTearDown(newManager.dispose);

      await _configureClassProfile(tester, oldManager, classNo: 3);
      await _configureClassProfile(tester, newManager, classNo: 4);

      oldManager.syscalls.registerService('sys-rtdb', (method, params) async {
        if (method == 'getClassTasks') {
          await oldGate.future;
          return <String, dynamic>{
            'ok': true,
            'status': 200,
            'data': _classTaskSnapshot(
              schoolCode: 'yangdong_ms',
              classId: '2-3',
              id: 'old-class-task',
              title: '이전 학급 과제',
              updatedAtMs: DateTime(2026, 12, 27, 10, 0).millisecondsSinceEpoch,
            ),
          };
        }
        return const <String, dynamic>{'ok': true, 'status': 200};
      });
      newManager.syscalls.registerService('sys-rtdb', (method, params) async {
        if (method == 'getClassTasks') {
          return <String, dynamic>{
            'ok': true,
            'status': 200,
            'data': _classTaskSnapshot(
              schoolCode: 'yangdong_ms',
              classId: '2-4',
              id: 'new-class-task',
              title: '새 학급 과제',
              updatedAtMs: DateTime(2026, 12, 27, 10, 1).millisecondsSinceEpoch,
            ),
          };
        }
        return const <String, dynamic>{'ok': true, 'status': 200};
      });

      await tester.pumpWidget(_wrapTaskCard(oldManager));
      await _pumpBounded(tester, ticks: 4);
      expect(find.text('이전 학급 과제'), findsNothing);

      // Manager swap: didUpdateWidget resets _lastTasksVersion and starts a new load.
      await tester.pumpWidget(_wrapTaskCard(newManager));
      await _pumpBounded(tester, ticks: 8);
      expect(find.text('새 학급 과제'), findsOneWidget);

      // The slow response from the previous manager now arrives late.
      oldGate.complete();
      await _pumpBounded(tester, ticks: 8);
      expect(find.text('새 학급 과제'), findsOneWidget);
      expect(find.text('이전 학급 과제'), findsNothing);
    });

    testWidgets('switching to a null manager still invalidates the in-flight load',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final oldGate = Completer<void>();
      final oldManager = BodockModuleManager();
      addTearDown(oldManager.dispose);

      await _configureClassProfile(tester, oldManager, classNo: 3);

      oldManager.syscalls.registerService('sys-rtdb', (method, params) async {
        if (method == 'getClassTasks') {
          await oldGate.future;
          return <String, dynamic>{
            'ok': true,
            'status': 200,
            'data': _classTaskSnapshot(
              schoolCode: 'yangdong_ms',
              classId: '2-3',
              id: 'old-class-task',
              title: '이전 학급 과제',
              updatedAtMs: DateTime(2026, 12, 27, 10, 0).millisecondsSinceEpoch,
            ),
          };
        }
        return const <String, dynamic>{'ok': true, 'status': 200};
      });

      await tester.pumpWidget(_wrapTaskCard(oldManager));
      await _pumpBounded(tester, ticks: 4);

      // Manager removed: _loadItems still bumps _loadSeq before the m == null return.
      await tester.pumpWidget(_wrapTaskCard(null));
      await _pumpBounded(tester, ticks: 4);

      oldGate.complete();
      await _pumpBounded(tester, ticks: 8);
      expect(find.text('이전 학급 과제'), findsNothing);
    });
  });
}
