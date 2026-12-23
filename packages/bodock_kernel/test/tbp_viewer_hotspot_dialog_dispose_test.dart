import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'bodock_tbp_viewer_dialog hotspot dialogs own and dispose TextEditingControllers via StatefulWidget',
    () {
      final cwd = Directory.current.path;
      final repoRoot = cwd.endsWith('packages/bodock_kernel')
          ? Directory.current.parent.parent.path
          : cwd;
      final src = File(
        '$repoRoot/packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart',
      ).readAsStringSync();

      // Neither helper should allocate undisposed local TextEditingControllers.
      final pinStart = src.indexOf('Future<void> _showAddHotspotPinModal(');
      final listStart = src.indexOf('Future<void> _showHotspotsDialog()');
      final captureStart = src.indexOf('Future<void> _captureScreen()');
      expect(pinStart, greaterThanOrEqualTo(0));
      expect(listStart, greaterThan(pinStart));
      expect(captureStart, greaterThan(listStart));

      final pinBody = src.substring(pinStart, listStart);
      final listBody = src.substring(listStart, captureStart);
      expect(pinBody, isNot(contains('TextEditingController(')));
      expect(listBody, isNot(contains('TextEditingController(')));

      // Both StatefulWidget dialogs must dispose _titleCtrl and _urlCtrl.
      final pinStateIdx = src.indexOf('class _HotspotPinDialogState');
      final listStateIdx = src.indexOf('class _HotspotsListDialogState');
      expect(pinStateIdx, greaterThan(0));
      expect(listStateIdx, greaterThan(pinStateIdx));

      final pinState = src.substring(pinStateIdx, listStateIdx);
      final listState = src.substring(listStateIdx);
      expect(pinState, contains('_titleCtrl.dispose();'));
      expect(pinState, contains('_urlCtrl.dispose();'));
      expect(listState, contains('_titleCtrl.dispose();'));
      expect(listState, contains('_urlCtrl.dispose();'));
    },
  );
}
