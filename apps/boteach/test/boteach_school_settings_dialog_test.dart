import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:boteach/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'Bo-teach school settings dialog owns TextEditingControllers in a StatefulWidget and guards post-await setState',
    () {
      final source = File('lib/main.dart').readAsStringSync();

      expect(
        source,
        contains('class _BoteachSchoolSettingsDialog extends StatefulWidget'),
      );

      final methodStart = source.indexOf(
        'Future<void> _openSchoolSettingsDialog()',
      );
      expect(methodStart, greaterThan(-1));
      final methodEnd = source.indexOf('static Color _parseAccent', methodStart);
      expect(methodEnd, greaterThan(methodStart));
      final methodBody = source.substring(methodStart, methodEnd);

      expect(methodBody, isNot(contains('.dispose()')));
      final saveIdx = methodBody.indexOf('await _manager.saveOobeProfile(');
      final mountedIdx = methodBody.indexOf('if (!mounted) return;', saveIdx);
      final setStateIdx = methodBody.indexOf('setState(() {', saveIdx);

      expect(saveIdx, greaterThan(-1));
      expect(mountedIdx, greaterThan(saveIdx));
      expect(setStateIdx, greaterThan(mountedIdx));
    },
  );

  testWidgets(
    'Opening, saving, and dismissing school settings dialog does not throw after-dispose errors',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final manager = BodockModuleManager(syscalls: BodockSyscalls());
      addTearDown(manager.dispose);

      await tester.pumpWidget(BoteachApp(manager: manager));
      await tester.pump(const Duration(milliseconds: 200));

      // Open school settings dialog.
      await tester.tap(find.byIcon(Icons.settings_rounded));
      await tester.pumpAndSettle();

      expect(find.text('Bo-teach 학교 · 계정 설정'), findsOneWidget);

      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(fields, findsNWidgets(2));

      await tester.enterText(fields.at(0), 'school-777');
      await tester.enterText(fields.at(1), '보독 고등학교');
      await tester.tap(find.text('저장'));
      // Pump through the dialog exit animation and async saveOobeProfile.
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('보독 고등학교'), findsWidgets);
    },
  );
}
