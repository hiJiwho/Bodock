import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('bodock_integrated_module_view dialog controller lifecycle', () {
    test(
        'TBP link form and Drive file rename dialogs use dedicated StatefulWidgets that dispose their TextEditingControllers',
        () {
      final src = File(
        'lib/src/ui/bodock_integrated_module_view.dart',
      ).readAsStringSync();

      // Verify both dialog classes exist and dispose their controllers.
      expect(src, contains('class _BodockTbpLinkFormDialog extends StatefulWidget'));
      expect(src, contains('_titleCtrl.dispose();'));
      expect(src, contains('_urlCtrl.dispose();'));

      expect(
        src,
        contains('class _BodockRenameDriveFileDialog extends StatefulWidget'),
      );
      expect(src, contains('_ctrl.dispose();'));

      // Verify _showTbpLinkFormDialog and _showRenameDriveFileDialog delegate to them
      // instead of creating undisposed inline TextEditingControllers.
      final tbpMethodIdx = src.indexOf('Future<void> _showTbpLinkFormDialog(');
      expect(tbpMethodIdx, greaterThan(0));
      final tbpSlice = src.substring(tbpMethodIdx, tbpMethodIdx + 700);
      expect(tbpSlice, contains('_BodockTbpLinkFormDialog('));
      expect(tbpSlice, isNot(contains('TextEditingController(')));

      final renameDialogIdx = src.indexOf('_BodockRenameDriveFileDialog(');
      expect(renameDialogIdx, greaterThan(0));
    });
  });
}
