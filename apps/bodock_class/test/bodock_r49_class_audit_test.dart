@Timeout(Duration(seconds: 60))
library;

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/aosp_wallpaper.dart';
import 'package:bodock_class/widgets/folder_dialog.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

LauncherItem _folder({String title = '수업 폴더', List<LauncherItem> children = const []}) {
  return LauncherItem(
    id: 10,
    title: title,
    itemType: AospFavorites.itemTypeFolder,
    folderItems: children,
  );
}

Widget _host({required LauncherItem folder, required ValueChanged<String> onRename}) {
  return MaterialApp(
    home: Scaffold(
      body: FolderDialog(
        folder: folder,
        settings: const LauncherVisualSettings(),
        showNotificationDots: false,
        onLaunchItem: (_) {},
        onRemoveChild: (_) {},
        onRenameFolder: onRename,
      ),
    ),
  );
}

void main() {
  group('BDK-R49-06 [X12] FolderDialog name validation', () {
    testWidgets('folder name input is capped at 40 characters', (tester) async {
      await tester.pumpWidget(_host(folder: _folder(), onRename: (_) {}));
      await tester.pump();

      final field = find.byKey(const Key('folder_name_edit_field'));
      await tester.enterText(field, '가' * 60);
      await tester.pump();

      final textField = tester.widget<TextField>(field);
      expect(textField.maxLength, 40);
      expect(textField.controller!.text.length, 40);
    });

    testWidgets('an emptied name shows an inline hint and closing keeps the original title', (tester) async {
      final renames = <String>[];
      await tester.pumpWidget(_host(folder: _folder(), onRename: renames.add));
      await tester.pump();

      expect(find.byKey(const Key('folder_name_empty_hint')), findsNothing);

      final field = find.byKey(const Key('folder_name_edit_field'));
      await tester.enterText(field, '   ');
      await tester.pump();
      expect(find.byKey(const Key('folder_name_empty_hint')), findsOneWidget);
      expect(find.textContaining('원래 이름이 유지'), findsOneWidget);

      await tester.tap(find.byKey(const Key('folder_dialog_close_button')));
      await tester.pump();
      expect(renames, isEmpty);
    });

    testWidgets('a renamed folder collapses inner whitespace and trims', (tester) async {
      final renames = <String>[];
      await tester.pumpWidget(_host(folder: _folder(), onRename: renames.add));
      await tester.pump();

      final field = find.byKey(const Key('folder_name_edit_field'));
      await tester.enterText(field, '  내   폴더  ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      expect(renames, <String>['내 폴더']);
    });

    testWidgets('closing with an unchanged name never calls onRenameFolder', (tester) async {
      final renames = <String>[];
      await tester.pumpWidget(_host(folder: _folder(), onRename: renames.add));
      await tester.pump();

      await tester.tap(find.byKey(const Key('folder_dialog_close_button')));
      await tester.pump();
      expect(renames, isEmpty);
    });
  });

  group('BDK-R49-06 [X12] AOSP wallpaper presets render without null assertions', () {
    testWidgets('every wallpaper preset paints through the Material You painter', (tester) async {
      for (final preset in AospWallpaperPreset.values) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 320,
                height: 480,
                child: AospWallpaper(preset: preset),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull, reason: 'preset ${preset.name} failed to paint');
      }
    });
  });
}
