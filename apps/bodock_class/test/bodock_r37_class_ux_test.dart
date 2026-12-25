@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';

import 'package:bodock_class/features/teacher/cloud_notes_panel.dart';
import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BDK-R37-01: Bento 15x9 clean install includes TimetableDock 8x6', () {
    test('buildClassroomAutoWidgetSpecs includes TimetableDock 8x6 @(0,3) when timetable is sysmod service (135/135 cells, 0 overlap)', () async {
      final manager = BodockModuleManager(syscalls: BodockSyscalls());
      // Simulate clean install where timetable is Layer 1A system service (isService == true)
      // and first-party widgets (clock, assessment, cloud, meal) are installed.
      final cleanModules = [
        const BodockModuleManifest(
          id: 'timetable',
          name: '컴시간 시간표',
          version: '2.0.0',
          layer: BodockLayer.sysmod,
          entry: 'native',
          category: 'system',
          description: 'timetable service',
        ),
        const BodockModuleManifest(
          id: 'mod-clock',
          name: 'ClockDock',
          version: '0.7.3.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
          category: 'classroom',
          description: 'clock',
        ),
        const BodockModuleManifest(
          id: 'mod-assessment',
          name: 'TaskDock',
          version: '0.7.3.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
          category: 'classroom',
          description: 'tasks',
        ),
        const BodockModuleManifest(
          id: 'mod-cloud',
          name: 'CloudDock',
          version: '0.7.3.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
          category: 'classroom',
          description: 'cloud',
        ),
        const BodockModuleManifest(
          id: 'mod-meal',
          name: 'EatDock',
          version: '0.7.3.0',
          layer: BodockLayer.firstmod,
          entry: 'logic.js',
          category: 'classroom',
          description: 'meal',
        ),
      ];
      SharedPreferences.setMockInitialValues({
        'bodock_installed_modules_v1': BodockModuleManifest.encodeList(cleanModules),
      });
      await manager.loadLocalState();

      final specs = HomeScreen.buildClassroomAutoWidgetSpecs(manager);
      expect(specs.length, 5);

      final timetableSpec = specs.firstWhere(
        (s) => s.url == 'widget://bodock_daily_timetable',
      );
      expect(timetableSpec.cellX, 0);
      expect(timetableSpec.cellY, 3);
      expect(timetableSpec.spanX, 8);
      expect(timetableSpec.spanY, 6);

      // Verify 15x9 = 135/135 cells covered with 0 overlap
      final occupied = <String>{};
      for (final s in specs) {
        for (var x = s.cellX; x < s.cellX + s.spanX; x++) {
          for (var y = s.cellY; y < s.cellY + s.spanY; y++) {
            final cell = '$x,$y';
            expect(occupied.add(cell), isTrue, reason: 'Overlap at $cell');
          }
        }
      }
      expect(occupied.length, 135);
    });
  });

  group('BDK-R37-02: Cloud Notes LWW determinism, clock reversal, corrupt cache, and retry UI', () {
    test('mergeNotesWithRemote is order-independent on identical timestamps and suppresses tombstones', () {
      const ts = '2026-12-26T05:00:00.000Z';
      final localA = [
        {'id': 'n1', 'title': 'Alpha', 'body': 'local', 'updatedAt': ts},
        {'id': 'n2', 'title': 'Deleted', 'body': 'gone', 'updatedAt': ts},
      ];
      final remoteB = [
        {'id': 'n1', 'title': 'Beta', 'body': 'remote', 'updatedAt': ts},
        {'id': 'n2', 'title': 'Deleted', 'body': 'stale', 'updatedAt': ts},
      ];
      final tombs = {'n2': ts};

      final ab = CloudNotesPanel.mergeNotesWithRemote(
        localNotes: localA,
        localTombstones: tombs,
        remoteNotes: remoteB,
        remoteTombstones: const {},
      );
      final ba = CloudNotesPanel.mergeNotesWithRemote(
        localNotes: remoteB,
        localTombstones: const {},
        remoteNotes: localA,
        remoteTombstones: tombs,
      );

      expect(ab.notes.length, 1);
      expect(ba.notes.length, 1);
      expect(ab.notes.first['title'], ba.notes.first['title']);
      expect(ab.notes.any((n) => n['id'] == 'n2'), isFalse);
    });

    test('nextMonotonicUtcIso defeats device clock reversal', () {
      final notes = [
        {
          'id': 'n1',
          'title': 'Future',
          'body': 'x',
          'updatedAt': '2026-12-26T12:00:00.000Z',
        },
      ];
      final reversedNow = DateTime.utc(2025, 1, 1, 0, 0, 0);
      final nextIso = CloudNotesPanel.nextMonotonicUtcIso(
        notes: notes,
        tombstones: const {},
        now: reversedNow,
      );
      expect(
        CloudNotesPanel.parseIsoMs(nextIso),
        greaterThan(CloudNotesPanel.parseIsoMs('2026-12-26T12:00:00.000Z')),
      );
    });

    testWidgets('corrupt notes JSON still preserves tombstones and error banner retry button recovers', (tester) async {
      var getCalls = 0;
      SharedPreferences.setMockInitialValues({
        'bodock_oobe_profile_v1': jsonEncode({
          'role': 'teacher',
          'schoolId': 'S1',
          'roomId': 'roomA',
          'oobeCompleted': true,
        }),
        'bodock_teacher_cloud_notes_v2_roomA': '{CORRUPTED_JSON',
        'bodock_teacher_cloud_notes_tombstones_v2_roomA': jsonEncode({
          'n-deleted': '2026-12-26T05:00:00.000Z',
        }),
      });

      final syscalls = BodockSyscalls();
      final manager = BodockModuleManager(syscalls: syscalls);
      addTearDown(manager.dispose);
      // Register mock sys-rtdb AFTER BodockModuleManager construction so builtin registration doesn't overwrite it.
      syscalls.registerService('sys-rtdb', (action, params) async {
        if (action == 'get') {
          getCalls++;
          if (getCalls == 1) {
            throw StateError('network down');
          }
          return {
            'items': [
              {
                'id': 'n-deleted',
                'title': 'Stale Deleted',
                'body': 'should stay deleted',
                'updatedAt': '2026-12-26T04:00:00.000Z',
              },
              {
                'id': 'n-alive',
                'title': 'Live Note',
                'body': 'hello',
                'updatedAt': '2026-12-26T04:30:00.000Z',
              },
            ],
          };
        }
        return {'ok': true};
      });
      await tester.runAsync(() async {
        await manager.saveOobeProfile(
          role: 'teacher',
          schoolId: 'S1',
          roomId: 'roomA',
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CloudNotesPanel(manager: manager)),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 300));

      // First load failed -> Retry button must appear and be tappable
      expect(find.byKey(const Key('cloud_notes_retry_button')), findsOneWidget);
      await tester.tap(find.byKey(const Key('cloud_notes_retry_button')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 300));

      // Second load succeeded -> n-alive shown, n-deleted suppressed by preserved tombstone
      expect(find.text('Live Note'), findsOneWidget);
      expect(find.text('Stale Deleted'), findsNothing);
    });
  });
}
