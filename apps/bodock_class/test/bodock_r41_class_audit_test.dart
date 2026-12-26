@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:bodock_class/features/teacher/cloud_notes_panel.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 8}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('R41 Class App Audit Regressions', () {
    testWidgets(
      'R41-CN-05: CloudNotesPanel persists merged remote LWW notes back to SharedPreferences',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        await tester.runAsync(
          () => manager.saveOobeProfile(
            role: 'teacher',
            schoolId: 'S1',
            roomId: 'room_r41_persist',
          ),
        );

        manager.syscalls.registerService('sys-rtdb', (method, args) async {
          if (method == 'get') {
            return {
              'items': [
                {
                  'id': 'remote_1',
                  'title': '원격 메모 R41',
                  'body': '원격 본문',
                  'updatedAt': '2026-12-26T10:00:00.000Z',
                },
              ],
              'tombstones': {'deleted_1': '2026-12-26T09:00:00.000Z'},
            };
          }
          return {'ok': true};
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: CloudNotesPanel(manager: manager)),
          ),
        );
        await _pumpBounded(tester, ticks: 10);

        expect(find.text('원격 메모 R41'), findsOneWidget);
        final prefs = await SharedPreferences.getInstance();
        final cachedNotes =
            prefs.getString('bodock_teacher_cloud_notes_v2_room_r41_persist');
        expect(cachedNotes, isNotNull);
        final decoded = jsonDecode(cachedNotes!) as List;
        expect(
          decoded.any((e) => (e as Map)['id'] == 'remote_1'),
          isTrue,
        );
      },
    );

    test('Axis 8: Runner.rc preserves Bo-dock ProductName & Bodock FileDescription', () {
      final rc = File('windows/runner/Runner.rc');
      expect(rc.existsSync(), isTrue);
      final text = rc.readAsStringSync();
      expect(text, contains('VALUE "ProductName", "Bo-dock"'));
      expect(text, contains('VALUE "FileDescription", "Bodock"'));
      expect(text, contains('VALUE "OriginalFilename", "Bo-dock.exe"'));
    });
  });
}
