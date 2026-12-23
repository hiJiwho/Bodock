import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'bodock_pen_dock_view dialogs own TextEditingControllers inside StatefulWidget scope instead of disposing in finally after showDialog',
    () {
      final cwd = Directory.current.path;
      final repoRoot = cwd.endsWith('packages/bodock_kernel')
          ? Directory.current.parent.parent.path
          : cwd;
      final src = File(
        '$repoRoot/packages/bodock_kernel/lib/src/ui/bodock_pen_dock_view.dart',
      ).readAsStringSync();

      final openIdx = src.indexOf('Future<void> _openSlotManagerDialog()');
      final renameIdx = src.indexOf('Future<String?> _promptRenameSlot(');
      final exportIdx = src.indexOf('String _exportBaseName()');
      expect(openIdx, greaterThan(0));
      expect(renameIdx, greaterThan(openIdx));
      expect(exportIdx, greaterThan(renameIdx));

      final openBody = src.substring(openIdx, renameIdx);
      final renameBody = src.substring(renameIdx, exportIdx);

      expect(openBody, isNot(contains('newNameController.dispose()')));
      expect(openBody, contains('_PenDockOwnedTextControllerScope'));
      expect(renameBody, isNot(contains('ctrl.dispose()')));
      expect(renameBody, contains('_PenDockOwnedTextControllerScope'));

      final scopeIdx = src.indexOf('class _PenDockOwnedTextControllerScopeState');
      expect(scopeIdx, greaterThan(0));
      expect(src.substring(scopeIdx), contains('_controller.dispose();'));
    },
  );
}
