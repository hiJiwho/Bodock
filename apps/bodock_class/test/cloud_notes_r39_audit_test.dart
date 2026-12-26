@Timeout(Duration(seconds: 45))
library;

import 'dart:async';
import 'dart:convert';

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

  group('BDK-R39-02: CloudNotesPanel unmount flush, retry reset, length clamp & room isolation', () {
    testWidgets('pending save queued before unmount is still flushed to prefs and RTDB after dispose', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      await tester.runAsync(() => manager.saveOobeProfile(role: 'teacher', schoolId: 'S1', roomId: 'room_r39_unmount'));

      final setPayloads = <Map<String, dynamic>>[];
      final firstSetCompleter = Completer<Map<String, dynamic>>();
      var setCount = 0;

      manager.syscalls.registerService('sys-rtdb', (method, args) async {
        if (method == 'get') return {'ok': true, 'data': null};
        if (method == 'set') {
          setCount++;
          setPayloads.add(Map<String, dynamic>.from(args));
          if (setCount == 1) return firstSetCompleter.future;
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

      // Save #1 in flight
      await tester.enterText(find.byType(TextField).at(0), '메모 1');
      await tester.enterText(find.byType(TextField).at(1), '본문 1');
      await tester.tap(find.text('메모 저장'));
      await _pumpBounded(tester, ticks: 6);
      expect(setCount, 1);

      // Queue Save #2 while Save #1 is in flight
      await tester.enterText(find.byType(TextField).at(0), '메모 2');
      await tester.enterText(find.byType(TextField).at(1), '본문 2');
      await tester.tap(find.text('메모 저장'));
      await _pumpBounded(tester, ticks: 4);

      // Unmount widget BEFORE Save #1 finishes
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
      await _pumpBounded(tester, ticks: 4);

      // Release Save #1 -> queued Save #2 must still flush to prefs & RTDB!
      firstSetCompleter.complete({'ok': true});
      await _pumpBounded(tester, ticks: 10);

      expect(setCount, 2);
      final finalValue = setPayloads.last['value'] as Map<String, dynamic>;
      final finalItems = finalValue['items'] as List<dynamic>;
      expect(finalItems.length, 2);
      expect(finalItems.map((e) => (e as Map)['title']).toSet(), containsAll(['메모 1', '메모 2']));

      final prefs = await SharedPreferences.getInstance();
      final savedRaw = prefs.getString('bodock_teacher_cloud_notes_v2_room_r39_unmount');
      expect(savedRaw, isNotNull);
      final savedList = jsonDecode(savedRaw!) as List<dynamic>;
      expect(savedList.length, 2);
    });

    testWidgets('retry button re-enables after failed load retry instead of staying permanently stuck', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      await tester.runAsync(() => manager.saveOobeProfile(role: 'teacher', schoolId: 'S1', roomId: 'room_r39_retry'));

      var getCalls = 0;
      manager.syscalls.registerService('sys-rtdb', (method, args) async {
        if (method == 'get') {
          getCalls++;
          return {'ok': false, 'status': 503};
        }
        return {'ok': true};
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CloudNotesPanel(manager: manager)),
        ),
      );
      await _pumpBounded(tester, ticks: 8);
      expect(getCalls, 1);

      // First retry tap -> fails again (getCalls == 2)
      final retryBtn = find.byKey(const ValueKey('cloud_notes_retry_button'));
      expect(retryBtn, findsOneWidget);
      await tester.tap(retryBtn);
      await _pumpBounded(tester, ticks: 8);
      expect(getCalls, 2);

      // Second retry tap MUST NOT be stuck disabled -> triggers getCalls == 3
      await tester.tap(retryBtn);
      await _pumpBounded(tester, ticks: 8);
      expect(getCalls, 3);
    });

    testWidgets('clamps oversized title (>200) and body (>8000) to database.rules.json limits before RTDB write', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      await tester.runAsync(() => manager.saveOobeProfile(role: 'teacher', schoolId: 'S1', roomId: 'room_r39_len'));

      Map<String, dynamic>? lastSet;
      manager.syscalls.registerService('sys-rtdb', (method, args) async {
        if (method == 'get') return {'ok': true, 'data': null};
        if (method == 'set') {
          lastSet = Map<String, dynamic>.from(args);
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

      await tester.enterText(find.byType(TextField).at(0), 'T' * 250);
      await tester.enterText(find.byType(TextField).at(1), 'B' * 8500);
      await tester.tap(find.text('메모 저장'));
      await _pumpBounded(tester, ticks: 8);

      expect(lastSet, isNotNull);
      final items = (lastSet!['value'] as Map<String, dynamic>)['items'] as List<dynamic>;
      final note = items.first as Map<String, dynamic>;
      expect((note['title'] as String).length, lessThanOrEqualTo(CloudNotesPanel.maxTitleLength));
      expect((note['body'] as String).length, lessThanOrEqualTo(CloudNotesPanel.maxBodyLength));
      expect((note['id'] as String).length, lessThanOrEqualTo(128));
    });

    testWidgets('room switch does not block room B behind hanging room A save', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = BodockModuleManager();
      await tester.runAsync(() => manager.saveOobeProfile(role: 'teacher', schoolId: 'S1', roomId: 'room_r39_A'));

      final roomACompleter = Completer<Map<String, dynamic>>();
      final setPaths = <String>[];

      manager.syscalls.registerService('sys-rtdb', (method, args) async {
        if (method == 'get') return {'ok': true, 'data': null};
        if (method == 'set') {
          final path = args['path'] as String;
          setPaths.add(path);
          if (path == 'cloud_notes/room_r39_A') {
            return roomACompleter.future;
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

      // Trigger hanging save on Room A
      await tester.enterText(find.byType(TextField).at(0), 'Room A Note');
      await tester.tap(find.text('메모 저장'));
      await _pumpBounded(tester, ticks: 6);
      expect(setPaths, contains('cloud_notes/room_r39_A'));

      // Switch to Room B while Room A save is still pending
      await tester.runAsync(() => manager.saveOobeProfile(role: 'teacher', schoolId: 'S1', roomId: 'room_r39_B'));
      await _pumpBounded(tester, ticks: 8);

      // Save in Room B -> must proceed immediately without waiting for Room A
      await tester.enterText(find.byType(TextField).at(0), 'Room B Note');
      await tester.tap(find.text('메모 저장'));
      await _pumpBounded(tester, ticks: 6);
      expect(setPaths, contains('cloud_notes/room_r39_B'));

      // Cleanly complete Room A
      roomACompleter.complete({'ok': true});
      await _pumpBounded(tester, ticks: 4);
    });
  });
}
