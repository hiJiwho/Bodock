@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_class/models/classroom_routine_preset.dart';
import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/services/desktop_system_apps_service.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/aosp_popups.dart';
import 'package:bodock_class/widgets/launcher_icon.dart';
import 'package:bodock_class/widgets/workspace_grid.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R45-03 (P2 A3): DesktopSystemAppsService disk cache & TTL SWR', () {
    late Directory tmpDir;
    late File cacheFile;

    setUp(() async {
      DesktopSystemAppsService.resetForTest();
      tmpDir = await Directory.systemTemp.createTemp('bodock_r45_apps_cache_');
      cacheFile = File('${tmpDir.path}/desktop_apps_cache_v1.json');
      DesktopSystemAppsService.isWindowsOverride = true;
      DesktopSystemAppsService.isMacOsOverride = false;
      DesktopSystemAppsService.cacheFileOverride = cacheFile;
    });

    tearDown(() async {
      DesktopSystemAppsService.resetForTest();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test('fresh disk cache hit skips Process.start / scanner completely', () async {
      final now = DateTime.utc(2026, 12, 26, 12, 0, 0);
      DesktopSystemAppsService.clock = () => now;
      await cacheFile.writeAsString(jsonEncode({
        'schemaVersion': DesktopSystemAppsService.cacheSchemaVersion,
        'platform': 'windows',
        'scannedAtEpochMs': now.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
        'items': [
          {'name': 'Chrome', 'path': r'C:\ProgramData\Chrome.lnk'},
          {'name': 'Notepad', 'path': r'C:\ProgramData\Notepad.lnk'},
        ],
      }));

      var scanCalls = 0;
      DesktopSystemAppsService.windowsProcessRunnerOverride = (exe, args) async {
        scanCalls++;
        return ProcessResult(1, 0, '[]', '');
      };

      final apps = await DesktopSystemAppsService.scanDesktopApps();
      expect(apps.length, 2);
      expect(apps.map((a) => a.title), ['Chrome', 'Notepad']);
      expect(scanCalls, 0);
    });

    test('expired TTL returns stale cache immediately and triggers background refresh', () async {
      final now = DateTime.utc(2026, 12, 26, 12, 0, 0);
      DesktopSystemAppsService.clock = () => now;
      DesktopSystemAppsService.cacheTtl = const Duration(hours: 1);
      await cacheFile.writeAsString(jsonEncode({
        'schemaVersion': DesktopSystemAppsService.cacheSchemaVersion,
        'platform': 'windows',
        'scannedAtEpochMs': now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
        'items': [
          {'name': 'OldApp', 'path': r'C:\ProgramData\OldApp.lnk'},
        ],
      }));

      var scanCalls = 0;
      final scanCompleter = Completer<ProcessResult>();
      DesktopSystemAppsService.windowsProcessRunnerOverride = (exe, args) {
        scanCalls++;
        return scanCompleter.future;
      };

      final refreshedCompleter = Completer<List<LauncherItem>>();
      final immediate = await DesktopSystemAppsService.scanDesktopApps(
        onRefreshed: (items) {
          if (!refreshedCompleter.isCompleted) {
            refreshedCompleter.complete(items);
          }
        },
      );

      // Returned immediately before background process completes
      expect(immediate.map((a) => a.title), ['OldApp']);
      expect(scanCalls, 1);

      scanCompleter.complete(
        ProcessResult(
          1,
          0,
          jsonEncode([
            {'name': 'FreshApp', 'path': r'C:\ProgramData\FreshApp.lnk'},
          ]),
          '',
        ),
      );
      final refreshed = await refreshedCompleter.future;
      expect(refreshed.map((a) => a.title), ['FreshApp']);

      // Subsequent call hits updated fresh cache with zero extra scans
      final second = await DesktopSystemAppsService.scanDesktopApps();
      expect(second.map((a) => a.title), ['FreshApp']);
      expect(scanCalls, 1);
    });

    test('corrupt or mismatched-schema disk cache falls back to live scan', () async {
      await cacheFile.writeAsString('{broken-json');
      var scanCalls = 0;
      DesktopSystemAppsService.windowsProcessRunnerOverride = (exe, args) async {
        scanCalls++;
        return ProcessResult(
          1,
          0,
          jsonEncode([
            {'name': 'RecoveredApp', 'path': r'C:\ProgramData\RecoveredApp.lnk'},
          ]),
          '',
        );
      };

      final apps = await DesktopSystemAppsService.scanDesktopApps();
      expect(scanCalls, 1);
      expect(apps.map((a) => a.title), ['RecoveredApp']);
    });
  });

  group('BDK-R45-04 (P2 A4): WorkspaceGrid right-click menu anchors to icon rect within viewport', () {
    testWidgets('bottom-right icon right-click flips popup above icon inside screen bounds', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const settings = LauncherVisualSettings();
      const item = LauncherItem(
        id: 42,
        title: '우하단 앱',
        itemType: AospFavorites.itemTypeApplication,
        container: AospFavorites.containerDesktop,
        screenId: 0,
        cellX: 14,
        cellY: 8,
        spanX: 1,
        spanY: 1,
        packageName: 'com.bodock.test.corner',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox.expand(
              child: Builder(
                builder: (hostCtx) => WorkspaceGrid(
                  screenId: 0,
                  countX: 15,
                  countY: 9,
                  engineCellWidth: 80,
                  engineCellHeight: 72,
                  previewResult: null,
                  items: const [item],
                  settings: settings,
                  showNotificationDots: false,
                  activeDraggedId: null,
                  resizingItemId: null,
                  onTapItem: (_) {},
                  onItemSecondaryTap: (tapped, globalPos, {anchorContext}) {
                    expect(anchorContext, isNotNull);
                    showItemContextPopup(
                      hostCtx,
                      globalPos,
                      tapped,
                      settings,
                      anchorContext: anchorContext,
                    );
                  },
                  onResizeDelta: (_, _, _) {},
                  onExitResize: () {},
                  onEmptySpaceMenu: (_) {},
                  onDragStart: (_) {},
                  onDragPreview: (_, _, _, _) {},
                  onDragCommit: (_, _, _, _) {},
                  onDropOnItem: (_, _) {},
                  onDragEnd: () {},
                  now: DateTime(2026, 12, 26, 10, 0),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final iconFinder = find.byType(LauncherIcon);
      expect(iconFinder, findsOneWidget);
      final iconRect = tester.getRect(iconFinder);

      await tester.tapAt(iconRect.center, buttons: kSecondaryMouseButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final removeFinder = find.byKey(const Key('item_option_remove'));
      expect(removeFinder, findsOneWidget);
      final menuSurface = find.ancestor(
        of: removeFinder,
        matching: find.byType(Material),
      ).first;
      final menuRect = tester.getRect(menuSurface);

      // Menu stays clamped within viewport margin
      expect(menuRect.left, greaterThanOrEqualTo(kAospPopupViewportMargin - 1.0));
      expect(menuRect.right, lessThanOrEqualTo(1280.0 - kAospPopupViewportMargin + 1.0));
      expect(menuRect.top, greaterThanOrEqualTo(kAospPopupViewportMargin - 1.0));
      expect(menuRect.bottom, lessThanOrEqualTo(720.0 - kAospPopupViewportMargin + 1.0));
      // Anchored near bottom-right icon (flipped above or right-aligned)
      expect(menuRect.right, greaterThan(900.0));
    });
  });

  group('BDK-R45-06 (P1 A7): ClassroomRoutinePreset corrupt/NaN/deep JSON & grid bounds', () {
    test('fromJson survives NaN, Infinity, wrong types, deep nesting, and oversized grids', () {
      Map<String, dynamic> deepNode(int depth) {
        if (depth <= 0) return {'title': 'leaf'};
        return {'title': 'folder-$depth', 'folderItems': [deepNode(depth - 1)]};
      }

      final corruptJson = <String, dynamic>{
        'id': 123,
        'name': ['not-a-string'],
        'isBuiltIn': 'yes',
        'countX': 999999,
        'countY': double.nan,
        'hotseatCount': double.infinity,
        'screenOrder': [double.nan, double.infinity, -5, 'bad', 1],
        'items': [
          {
            'title': 42,
            'itemType': 'bad',
            'spanX': double.nan,
            'spanY': double.infinity,
            'cellX': -99,
            'screenId': -3,
            'teacherOnly': 'nope',
            'folderItems': [deepNode(100)],
          },
        ],
        'hotseat': 'not-a-list',
      };

      final preset = ClassroomRoutinePreset.fromJson(corruptJson);
      expect(preset.countX, lessThanOrEqualTo(PresetItemSpec.maxGridDimension));
      expect(preset.countY, greaterThanOrEqualTo(1));
      expect(preset.hotseatCount, lessThanOrEqualTo(ClassroomRoutinePreset.maxHotseatItems));
      expect(preset.items.length, 1);

      // resolveForGrid must never throw even with degenerate targetCountX/Y == 0
      final resolved = preset.resolveForGrid(
        targetCountX: 0,
        targetCountY: 0,
        hasVerticalHotseat: false,
        hotseatCount: 6,
      );
      expect(resolved.restoreMap, isNotEmpty);
    });
  });
}
