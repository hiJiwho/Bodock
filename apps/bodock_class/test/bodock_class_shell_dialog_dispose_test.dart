import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'bodock_class_shell dialogs own TextEditingControllers in dedicated StatefulWidgets',
    () {
      final source =
          File('lib/screens/bodock_class_shell.dart').readAsStringSync();

      expect(
        source,
        contains('class _SpecialRoomSettingsDialog extends StatefulWidget'),
      );
      expect(
        source,
        contains('class _SchoolProfileSettingsDialog extends StatefulWidget'),
      );
      expect(
        source,
        contains('class _ImagePathInputDialog extends StatefulWidget'),
      );
      expect(
        source,
        contains('class _QuickModuleSearchDialog extends StatefulWidget'),
      );

      // No local dialog controller disposed in a finally block right after showDialog.
      for (final name in <String>[
        'roomCtrl',
        'abbrCtrl',
        'schoolCtrl',
        'codeCtrl',
        'gradeCtrl',
        'classCtrl',
        'ctrl',
      ]) {
        expect(
          RegExp('(?<![_a-zA-Z])$name\\.dispose\\(\\)').hasMatch(source),
          isFalse,
          reason: 'Local controller $name should not be disposed in caller finally block',
        );
      }
    },
  );
}
