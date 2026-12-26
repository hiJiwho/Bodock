@Timeout(Duration(seconds: 60))
library;

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/widgets/launcher_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('R47 class audit regressions', () {
    test('ReorderPreviewResult.fromJson skips malformed entries without throwing', () {
      final result = ReorderPreviewResult.fromJson(<String, dynamic>{
        'isSolution': true,
        'targetCellX': 1,
        'targetCellY': 2,
        'placements': [
          'bad-entry',
          {'id': null, 'cellX': 0, 'cellY': 0, 'spanX': 1, 'spanY': 1},
          {'id': 7, 'cellX': 'nope', 'cellY': 0, 'spanX': 1, 'spanY': 1},
          {'id': 42, 'cellX': 2, 'cellY': 3, 'spanX': 1, 'spanY': 1},
        ],
      });
      expect(result.isSolution, isTrue);
      expect(result.placements.keys, [42]);
      expect(result.placements[42]?.cellX, 2);
      expect(result.placements[42]?.cellY, 3);
    });

    testWidgets('LauncherIcon does not throw when iconSize < 28 inside bounded constraints', (tester) async {
      final item = LauncherItem(
        id: 1,
        title: 'Test',
        itemType: LauncherSettings.itemTypeApplication,
        cellX: 0,
        cellY: 0,
        colorValue: 0xFF2196F3,
        iconData: Icons.apps,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 60,
              height: 60,
              child: LauncherIcon(
                item: item,
                iconSize: 20,
                showLabel: false,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
