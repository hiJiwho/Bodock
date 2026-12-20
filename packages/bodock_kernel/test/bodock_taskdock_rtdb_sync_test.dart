import 'dart:async';
import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSseHttpClient extends http.BaseClient {
  _FakeSseHttpClient(this._controller);

  final StreamController<List<int>> _controller;
  final List<Uri> requestedUris = <Uri>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestedUris.add(request.url);
    return http.StreamedResponse(
      _controller.stream,
      200,
      headers: const {'content-type': 'text/event-stream'},
    );
  }
}


class _StubNoopHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(const Stream<List<int>>.empty(), 403);
  }
}

void main() {
  group('BodockClassTaskSync unit tests (schema, merge, migration, tombstones)', () {
    test('builds normalized RTDB path or null when unconfigured', () {
      expect(
        BodockClassTaskSync.buildRtdbPath(
          schoolId: 'YANGDONG_MS',
          grade: 2,
          classNo: 3,
        ),
        'class_tasks/yangdong_ms/2-3',
      );
      expect(
        BodockClassTaskSync.buildRtdbPath(schoolId: '', grade: 2, classNo: 3),
        isNull,
      );
      expect(
        BodockClassTaskSync.buildRtdbPath(
          schoolId: 'YANGDONG_MS',
          grade: 0,
          classNo: 3,
        ),
        isNull,
      );
    });

    test('migrates pre-existing local tasks without loss when remote is empty or partial', () {
      final local = <Map<String, dynamic>>[
        {
          'id': 'local-1',
          'subject': '국어',
          'title': '로컬 독후감',
          'dday': 'D-3',
          'priority': '보통',
          'done': false,
          'updatedAt': 1000,
        },
      ];
      final remoteSnapshot = BodockClassTaskSync.parseRemoteSnapshot({
        'schoolCode': 'yangdong_ms',
        'classId': '2-3',
        'updatedAt': 2000,
        'items': {
          'remote-1': {
            'id': 'remote-1',
            'subject': '수학',
            'title': '교사 출제 수행평가',
            'dday': 'D-2',
            'priority': '높음',
            'done': false,
            'updatedAt': 2000,
          },
        },
      });

      final merged = BodockClassTaskSync.merge(
        localItems: local,
        localTombstones: const <String, int>{},
        remote: remoteSnapshot,
        nowMs: 3000,
      );

      expect(merged.changedLocal, isTrue);
      expect(merged.needsRemotePush, isTrue);
      final titles = merged.items.map((e) => e['title']).toSet();
      expect(titles, containsAll(<String>['로컬 독후감', '교사 출제 수행평가']));
    });

    test('resolves concurrent edits by updatedAt and propagates deletions via tombstones', () {
      final local = <Map<String, dynamic>>[
        {
          'id': 't1',
          'subject': '영어',
          'title': '구버전 제목',
          'done': false,
          'updatedAt': 1000,
        },
        {
          'id': 't-deleted',
          'subject': '과학',
          'title': '삭제될 과제',
          'done': false,
          'updatedAt': 1500,
        },
      ];
      final remoteSnapshot = BodockClassTaskSync.parseRemoteSnapshot({
        'schoolCode': 'yangdong_ms',
        'classId': '2-3',
        'updatedAt': 2500,
        'items': {
          't1': {
            'id': 't1',
            'subject': '영어',
            'title': '최신 수정 제목',
            'done': true,
            'updatedAt': 2000,
          },
        },
        'tombstones': {
          't-deleted': 2200,
        },
      });

      final merged = BodockClassTaskSync.merge(
        localItems: local,
        localTombstones: const <String, int>{},
        remote: remoteSnapshot,
        nowMs: 3000,
      );

      expect(merged.changedLocal, isTrue);
      expect(merged.items.length, 1);
      expect(merged.items.single['id'], 't1');
      expect(merged.items.single['title'], '최신 수정 제목');
      expect(merged.items.single['done'], isTrue);
      expect(merged.tombstones['t-deleted'], 2200);
    });
  });

  group('TaskDock RTDB classroom sharing, offline fallback & SSE sync', () {
    const teacherTaskManifest = BodockModuleManifest(
      id: 'mod-assessment-teacher',
      name: 'TaskDock · 교사',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
    );
    const classTaskManifest = BodockModuleManifest(
      id: 'mod-assessment',
      name: 'TaskDock',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      entry: 'logic.js',
    );

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets(
      'teacher add/complete/delete syncs to classroom TaskDock via RTDB and reverse direction works',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Shared in-memory RTDB store simulating Firebase RTDB node.
        final sharedRtdb = <String, dynamic>{};

        void attachMockRtdb(BodockModuleManager m) {
          m.syscalls.registerService('sys-rtdb', (method, params) async {
            final school =
                (params['schoolCode'] ?? params['schoolId'] ?? m.schoolId)
                    .toString()
                    .trim()
                    .toLowerCase();
            final classId =
                (params['classId'] ?? params['targetClass'] ?? '${m.grade}-${m.classNo}')
                    .toString()
                    .trim();
            final path = 'class_tasks/$school/$classId';
            if (method == 'getClassTasks') {
              return <String, dynamic>{
                'ok': true,
                'status': 200,
                'path': path,
                'data': sharedRtdb[path],
              };
            }
            if (method == 'setClassTasks') {
              final payload = BodockClassTaskSync.buildRtdbPayload(
                schoolCode: school,
                classId: classId,
                items: BodockClassTaskSync.parseItems(params['items']),
                tombstones:
                    BodockClassTaskSync.parseTombstones(params['tombstones']),
                updatedBy: (params['updatedBy'] ?? m.userRole).toString(),
                nowMs: (params['updatedAt'] as num?)?.toInt(),
              );
              sharedRtdb[path] = payload;
              return <String, dynamic>{
                'ok': true,
                'status': 200,
                'path': path,
              };
            }
            return const <String, dynamic>{'ok': true, 'status': 200};
          });
        }

        final teacherManager = BodockModuleManager();
        final studentManager = BodockModuleManager();
        addTearDown(teacherManager.dispose);
        addTearDown(studentManager.dispose);
        teacherManager.configureClassroomAlertHttpClientForTest(_StubNoopHttpClient());
        studentManager.configureClassroomAlertHttpClientForTest(_StubNoopHttpClient());
        await tester.runAsync(() async {
          await teacherManager.saveOobeProfile(
            role: 'teacher',
            schoolName: '양동중학교',
            schoolId: 'YANGDONG_MS',
            grade: 2,
            classNo: 3,
          );
          await studentManager.saveOobeProfile(
            role: 'class',
            schoolName: '양동중학교',
            schoolId: 'YANGDONG_MS',
            grade: 2,
            classNo: 3,
          );
        });
        attachMockRtdb(teacherManager);
        attachMockRtdb(studentManager);

        // 1) Teacher opens TaskDock and adds a task.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                manager: teacherManager,
                module: teacherTaskManifest,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.byKey(const Key('bodock_assessment_sync_badge')),
          findsOneWidget,
        );
        expect(find.text('학급 실시간 공유'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('bodock_assessment_title_input')),
          '수학 수행평가 제출',
        );
        await tester.tap(find.text('추가'));
        await tester.pump(const Duration(milliseconds: 150));

        expect(sharedRtdb.containsKey('class_tasks/yangdong_ms/2-3'), isTrue);
        final storedPayload =
            sharedRtdb['class_tasks/yangdong_ms/2-3'] as Map<String, dynamic>;
        expect(storedPayload['schoolCode'], 'yangdong_ms');
        expect(storedPayload['classId'], '2-3');
        expect((storedPayload['items'] as Map).length, 1);

        // 2) Student/classroom TaskDock loads and displays teacher's task in real time.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                manager: studentManager,
                module: classTaskManifest,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.text('수행평가 제출'), findsOneWidget);

        // 3) Reverse direction: Student toggles completion -> syncs back to RTDB -> Teacher sees done=true!
        await tester.fling(find.text('수행평가 제출'), const Offset(650, 0), 1000);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        final syncedToTeacher = (await tester.runAsync(
          () => teacherManager.loadClassroomTasks(syncRemote: true),
        ))!;
        expect(syncedToTeacher.length, 1);
        expect(syncedToTeacher.single['done'], isTrue);

        // 4) Deletion propagation: Student clears completed -> tombstone syncs to RTDB -> Teacher removes it.
        await tester.tap(
          find.byKey(const Key('bodock_assessment_clear_done_button')),
        );
        await tester.pump(const Duration(milliseconds: 200));

        final afterDeleteOnTeacher = (await tester.runAsync(
          () => teacherManager.loadClassroomTasks(syncRemote: true),
        ))!;
        expect(afterDeleteOnTeacher, isEmpty);

        // Clean up active sync timers before widget test finishes.
        teacherManager.stopClassTasksSync();
        studentManager.stopClassTasksSync();
      },
    );

    testWidgets(
      'RTDB SSE stream pushes real-time updates directly into classroom manager and TaskDock UI',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final sseController = StreamController<List<int>>();
        addTearDown(sseController.close);
        final fakeClient = _FakeSseHttpClient(sseController);

        final studentManager = BodockModuleManager();
        await tester.runAsync(() async {
          await studentManager.saveOobeProfile(
            role: 'class',
            schoolName: '양동중학교',
            schoolId: 'YANGDONG_MS',
            grade: 2,
            classNo: 3,
          );
        });
        studentManager.configureClassroomAlertHttpClientForTest(fakeClient);
        studentManager.syscalls.registerService('sys-rtdb', (m, p) async {
          if (m == 'getClassTasks') {
            return const <String, dynamic>{'ok': true, 'data': null};
          }
          return const <String, dynamic>{'ok': true};
        });
        addTearDown(studentManager.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                manager: studentManager,
                module: classTaskManifest,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          fakeClient.requestedUris.any(
            (u) => u.path.endsWith('/class_tasks/yangdong_ms/2-3.json'),
          ),
          isTrue,
        );

        // Emit an SSE `put` event simulating a teacher writing a new task to RTDB.
        final eventData = jsonEncode({
          'path': '/',
          'data': {
            'schoolCode': 'yangdong_ms',
            'classId': '2-3',
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
            'items': {
              'task-sse-1': {
                'id': 'task-sse-1',
                'subject': '과학',
                'title': 'SSE 실시간 실험 과제',
                'dday': 'D-1',
                'priority': '높음',
                'done': false,
                'updatedAt': DateTime.now().millisecondsSinceEpoch,
              },
            },
          },
        });
        sseController.add(utf8.encode('event: put\ndata: $eventData\n\n'));
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.text('SSE 실시간 실험 과제'), findsOneWidget);
        studentManager.stopClassTasksSync();
      },
    );

    test(
      'falls back safely to local KV when RTDB is offline/403 and preserves local data on migration',
      () async {
        final manager = BodockModuleManager();
        await manager.saveOobeProfile(
          role: 'teacher',
          schoolName: '양동중학교',
          schoolId: 'YANGDONG_MS',
          grade: 2,
          classNo: 3,
        );
        addTearDown(manager.dispose);

        // Seed pre-existing local KV data BEFORE RTDB sync.
        await manager.syscalls.kvSet('mod-assessment', 'items', [
          {
            'id': 'legacy-local-1',
            'subject': '역사',
            'title': '기존 로컬 과제',
            'dday': 'D-4',
            'priority': '보통',
            'done': false,
          },
        ]);

        var rtdbOnline = false;
        Map<String, dynamic>? pushedToRtdb;
        manager.syscalls.registerService('sys-rtdb', (method, params) async {
          if (!rtdbOnline) {
            return const <String, dynamic>{
              'ok': false,
              'status': 503,
              'offlineCached': true,
              'error': 'network_offline',
            };
          }
          if (method == 'getClassTasks') {
            return <String, dynamic>{
              'ok': true,
              'status': 200,
              'data': {
                'schoolCode': 'yangdong_ms',
                'classId': '2-3',
                'updatedAt': 5000,
                'items': {
                  'remote-only-1': {
                    'id': 'remote-only-1',
                    'subject': '영어',
                    'title': '원격 과제',
                    'dday': 'D-2',
                    'priority': '높음',
                    'done': false,
                    'updatedAt': 5000,
                  },
                },
              },
            };
          }
          if (method == 'setClassTasks') {
            pushedToRtdb = BodockClassTaskSync.buildRtdbPayload(
              schoolCode: 'yangdong_ms',
              classId: '2-3',
              items: BodockClassTaskSync.parseItems(params['items']),
              tombstones:
                  BodockClassTaskSync.parseTombstones(params['tombstones']),
            );
            return const <String, dynamic>{'ok': true, 'status': 200};
          }
          return const <String, dynamic>{'ok': true};
        });

        // 1) Offline load keeps local task and flags offline fallback.
        final offlineLoaded = await manager.loadClassroomTasks(syncRemote: true);
        expect(manager.classTasksOfflineFallback, isTrue);
        expect(offlineLoaded.length, 1);
        expect(offlineLoaded.single['title'], '기존 로컬 과제');

        // 2) Come back online -> merges remote + local and pushes merged payload to RTDB!
        rtdbOnline = true;
        final onlineLoaded = await manager.loadClassroomTasks(syncRemote: true);
        expect(manager.classTasksOfflineFallback, isFalse);
        expect(
          onlineLoaded.map((e) => e['title']).toSet(),
          containsAll(<String>['기존 로컬 과제', '원격 과제']),
        );
        expect(pushedToRtdb, isNotNull);
        expect((pushedToRtdb!['items'] as Map).length, 2);
      },
    );

    test('unconfigured single-user mode stays 100% local without RTDB calls', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      var rtdbCalled = false;
      manager.syscalls.registerService('sys-rtdb', (method, params) async {
        rtdbCalled = true;
        return const <String, dynamic>{'ok': true};
      });

      expect(manager.isClassTasksSyncConfigured, isFalse);
      final saveRes = await manager.saveClassroomTasks([
        {
          'id': 'solo-1',
          'subject': '공통',
          'title': '단독 로컬 할 일',
          'done': false,
        },
      ]);
      expect(saveRes['localOnly'], isTrue);
      expect(rtdbCalled, isFalse);

      final reloaded = await manager.loadClassroomTasks(syncRemote: true);
      expect(rtdbCalled, isFalse);
      expect(reloaded.length, 1);
      expect(reloaded.single['title'], '단독 로컬 할 일');
    });
  });
}
