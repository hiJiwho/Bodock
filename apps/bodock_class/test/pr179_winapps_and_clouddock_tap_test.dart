import 'dart:convert';
import 'dart:io';

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/services/desktop_system_apps_service.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PR #179 [1] Disconnected HOME CloudDock widget body tap', () {
    LauncherItem buildCloudItem() => LauncherItem(
          id: 1791,
          title: 'CloudDock',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          packageName: 'widget.bodock_cloud_storage',
          url: 'widget://bodock_cloud_storage',
          spanX: 4,
          spanY: 3,
          colorValue: 0xFF2563EB,
        );

    testWidgets('tapping disconnected CloudDock widget body invokes onOpenCloud', (
      WidgetTester tester,
    ) async {
      var openedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                height: 260,
                child: WebWidgetCard(
                  item: buildCloudItem(),
                  settings: const LauncherVisualSettings(),
                  isResizing: false,
                  onOpen: () => openedCount++,
                  onSecondaryTap: null,
                  onResizeDelta: (_, _) {},
                  onExitResize: () {},
                  now: DateTime(2026, 12, 23, 15, 0, 0),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final bodyFinder = find.byKey(const Key('clouddock_disconnected_body_tap'));
      expect(bodyFinder, findsOneWidget);

      await tester.tap(bodyFinder);
      await tester.pump();
      expect(openedCount, 1);
    });

    testWidgets('tapping QR refresh button stays independent and does not invoke onOpenCloud', (
      WidgetTester tester,
    ) async {
      var openedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                height: 260,
                child: WebWidgetCard(
                  item: buildCloudItem(),
                  settings: const LauncherVisualSettings(),
                  isResizing: false,
                  onOpen: () => openedCount++,
                  onSecondaryTap: null,
                  onResizeDelta: (_, _) {},
                  onExitResize: () {},
                  now: DateTime(2026, 12, 23, 15, 0, 0),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final refreshFinder = find.byKey(const Key('clouddock_qr_refresh_button'));
      expect(refreshFinder, findsOneWidget);

      await tester.tap(refreshFinder);
      await tester.pump();
      expect(openedCount, 0);
    });

    testWidgets('tapping disconnected body while resizing does not invoke onOpenCloud', (
      WidgetTester tester,
    ) async {
      var openedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                height: 260,
                child: WebWidgetCard(
                  item: buildCloudItem(),
                  settings: const LauncherVisualSettings(),
                  isResizing: true,
                  onOpen: () => openedCount++,
                  onSecondaryTap: null,
                  onResizeDelta: (_, _) {},
                  onExitResize: () {},
                  now: DateTime(2026, 12, 23, 15, 0, 0),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final bodyFinder = find.byKey(const Key('clouddock_disconnected_body_tap'));
      expect(bodyFinder, findsOneWidget);

      await tester.tap(bodyFinder, warnIfMissed: false);
      await tester.pump();
      expect(openedCount, 0);
    });
  });

  group('PR #179 [3] DesktopSystemAppsService Windows scan hardening', () {
    tearDown(DesktopSystemAppsService.resetForTest);

    test('default timeout is 40s and retries once after initial failure', () async {
      expect(
        DesktopSystemAppsService.windowsScanTimeout,
        const Duration(seconds: 40),
      );

      var attempts = 0;
      DesktopSystemAppsService.isWindowsOverride = true;
      DesktopSystemAppsService.windowsScanTimeout = const Duration(milliseconds: 200);
      DesktopSystemAppsService.windowsProcessRunnerOverride = (exe, args) async {
        attempts++;
        if (attempts == 1) {
          return ProcessResult(101, 1, '', 'transient powershell error');
        }
        final payload = jsonEncode([
          {
            'name': 'Notepad',
            'path': r'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Notepad.lnk',
            'iconBase64': null,
          },
        ]);
        return ProcessResult(102, 0, payload, '');
      };

      final apps = await DesktopSystemAppsService.scanDesktopApps();
      expect(attempts, 2);
      expect(apps.length, 1);
      expect(apps.first.title, 'Notepad');
      expect(apps.first.packageName, startsWith('win:'));
    });

    test('retries once after TimeoutException and succeeds on second attempt', () async {
      var attempts = 0;
      DesktopSystemAppsService.isWindowsOverride = true;
      DesktopSystemAppsService.windowsScanTimeout = const Duration(milliseconds: 40);
      DesktopSystemAppsService.windowsProcessRunnerOverride = (exe, args) async {
        attempts++;
        if (attempts == 1) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          return ProcessResult(201, 0, '[]', '');
        }
        final payload = jsonEncode([
          {
            'name': 'Calculator',
            'path': r'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Calc.lnk',
            'iconBase64': null,
          },
        ]);
        return ProcessResult(202, 0, payload, '');
      };

      final apps = await DesktopSystemAppsService.scanDesktopApps();
      expect(attempts, 2);
      expect(apps.length, 1);
      expect(apps.first.title, 'Calculator');
    });
  });
}
