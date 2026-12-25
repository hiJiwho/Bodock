@Timeout(Duration(seconds: 45))
library;

import 'dart:async';

import 'package:bodock_class/features/teacher/cloud_notes_panel.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 6}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R38-02: CloudNotesPanel save serialization, room-switch & dispose safety', () {
    testWidgets('overlapping add and delete serialize RTDB writes so final payload matches latest state', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      await tester.runAsync(() => manager.saveOobeProfile(role: 'teacher', schoolId: 'S1', roomId: 'room_r38_seq'));

      final setPayloads = <Map<String, dynamic>>[];
      final firstSetCompleter = Completer<Map<String, dynamic>>();
      var setCount = 0;

      manager.syscalls.registerService('sys-rtdb', (method, args) async {
        if (method == 'get') {
          return {'ok': true, 'data': null};
        }
        if (method == 'set') {
          setCount++;
          setPayloads.add(Map<String, dynamic>.from(args));
          if (setCount == 1) {
            return firstSetCompleter.future;
          }
          return {'ok': true};
        }
        return {'ok': true};
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CloudNotesPanel(manager: manager)),
        ),
      );
      await _pumpBounded(tester, ticks: 8);

      // Add note 1 -> triggers save #1 (held open by firstSetCompleter)
      await tester.enterText(find.byType(TextField).at(0), '메모 1');
      await tester.enterText(find.byType(TextField).at(1), '본문 1');
      await tester.tap(find.text('메모 저장'));
      await _pumpBounded(tester, ticks: 6);
      expect(setCount, 1);

      // Add note 2 while save #1 is still in flight -> must coalesce, NOT fire concurrent save #2 yet
      await tester.enterText(find.byType(TextField).at(0), '메모 2');
      await tester.enterText(find.byType(TextField).at(1), '본문 2');
      await tester.tap(find.text('메모 저장'));
      await _pumpBounded(tester, ticks: 4);
      expect(setCount, 1, reason: 'Overlapping save must wait for in-flight save');

      // Complete save #1 -> queued save #2 should now fire with BOTH notes
      firstSetCompleter.complete({'ok': true});
      await _pumpBounded(tester, ticks: 8);
      expect(setCount, 2);

      final lastValue = setPayloads.last['value'] as Map;
      final items = lastValue['items'] as List;
      expect(items.length, 2);
      expect(items.first['title'], '메모 2');
      expect(items.last['title'], '메모 1');

      manager.dispose();
    });

    testWidgets('room switch during in-flight save failure does not leak state or SnackBar into new room', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      await tester.runAsync(() => manager.saveOobeProfile(role: 'teacher', schoolId: 'S1', roomId: 'room_A'));

      final roomASetCompleter = Completer<Map<String, dynamic>>();
      final writtenPaths = <String>[];

      manager.syscalls.registerService('sys-rtdb', (method, args) async {
        if (method == 'get') {
          return {'ok': true, 'data': null};
        }
        if (method == 'set') {
          writtenPaths.add(args['path']?.toString() ?? '');
          if (args['path'] == 'cloud_notes/room_A') {
            return roomASetCompleter.future;
          }
          return {'ok': true};
        }
        return {'ok': true};
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CloudNotesPanel(manager: manager)),
        ),
      );
      await _pumpBounded(tester, ticks: 8);

      await tester.enterText(find.byType(TextField).at(0), 'A방 메모');
      await tester.tap(find.text('메모 저장'));
      await _pumpBounded(tester, ticks: 6);
      expect(writtenPaths, ['cloud_notes/room_A']);

      // Switch to room_B before room_A save resolves
      await tester.runAsync(() => manager.saveOobeProfile(role: 'teacher', schoolId: 'S1', roomId: 'room_B'));
      await _pumpBounded(tester, ticks: 6);

      // Now fail room_A save
      roomASetCompleter.complete({'ok': false, 'status': 500});
      await _pumpBounded(tester, ticks: 8);

      expect(find.text('A방 메모'), findsNothing);
      expect(find.textContaining('클라우드 동기화 실패'), findsNothing);
      expect(writtenPaths, isNot(contains('cloud_notes/room_B')));

      manager.dispose();
    });

    testWidgets('disposing panel while load/save are pending throws zero errors', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      await tester.runAsync(() => manager.saveOobeProfile(role: 'teacher', schoolId: 'S1', roomId: 'room_dispose'));

      final loadCompleter = Completer<Map<String, dynamic>>();
      manager.syscalls.registerService('sys-rtdb', (method, args) async {
        if (method == 'get') return loadCompleter.future;
        return {'ok': true};
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CloudNotesPanel(manager: manager)),
        ),
      );
      await _pumpBounded(tester, ticks: 4);

      // Unmount widget while load is still in flight
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
      await _pumpBounded(tester, ticks: 2);

      // Resolve after dispose — must not throw setState-after-dispose or ScaffoldMessenger error
      loadCompleter.complete({'ok': false, 'status': 503});
      await _pumpBounded(tester, ticks: 4);

      expect(tester.takeException(), isNull);
      manager.dispose();
    });
  });
}
