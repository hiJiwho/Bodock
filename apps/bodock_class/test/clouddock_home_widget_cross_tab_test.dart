import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    bodockWebResetCloudSessionBusForTest();
  });

  tearDown(() {
    bodockWebResetCloudSessionBusForTest();
  });

  testWidgets(
    'CloudDock home widget updates immediately on BroadcastChannel session_connected and clears expired state',
    (tester) async {
      final homeManager = BodockModuleManager();
      addTearDown(homeManager.dispose);

      homeManager.syscalls.registerService('sys-drive', (
        method,
        params,
      ) async {
        if (method == 'listFolder') {
          return <String, dynamic>{
            'ok': true,
            'origin': 'drive',
            'files': const <Map<String, dynamic>>[
              {'id': 'f1', 'name': '국어2-1.tbp'},
            ],
          };
        }
        return <String, dynamic>{'ok': true};
      });

      final item = LauncherItem(
        id: 701,
        title: 'CloudDock',
        itemType: AospFavorites.itemTypeCustomAppWidget,
        spanX: 4,
        spanY: 3,
        url: 'widget://bodock_cloud_storage',
        packageName: 'widget.bodock_cloud_storage',
        colorValue: 0xFF2563EB,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                height: 260,
                child: WebWidgetCard(
                  item: item,
                  settings: const LauncherVisualSettings(),
                  isResizing: false,
                  onOpen: () {},
                  onSecondaryTap: null,
                  onResizeDelta: (_, _) {},
                  onExitResize: () {},
                  now: DateTime(2026, 12, 23, 10, 0, 0),
                  manager: homeManager,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(homeManager.cloudConnected, isFalse);

      // Simulate sibling CloudDock popup completing OTP/QR approval
      bodockWebBroadcastCloudSession(<String, dynamic>{
        'type': 'session_connected',
        'senderId': 'popup-peer-widget-test',
        'accessToken': 'ya29.widget-sync-token',
        'teacherName': '김보독',
        'cloudId': 'OTP',
        'otp': '601947',
      });
      await tester.pump(const Duration(milliseconds: 100));

      expect(homeManager.cloudConnected, isTrue);
      expect(homeManager.cloudTeacherName, '김보독');
      expect(homeManager.cloudQrStatusText, isNot(contains('만료')));
      expect(find.textContaining('QR 세션 만료'), findsNothing);
      expect(find.text('김보독'), findsAtLeastNWidgets(1));
      expect(find.text('QR 대기'), findsNothing);

      // Verify zero-persistence for class role: no token persisted to KV
      final stored = await homeManager.syscalls.kvGet(
        'sys-auth',
        'class_drive_token',
      );
      expect(stored, isNull);

      // Simulate disconnect from sibling popup
      bodockWebBroadcastCloudSession(<String, dynamic>{
        'type': 'session_disconnected',
        'senderId': 'popup-peer-widget-test',
      });
      await tester.pump(const Duration(milliseconds: 100));

      expect(homeManager.cloudConnected, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'PR #178: CloudDock widget QR refresh button responds on the very 1st tap in side-by-side and stacked layouts',
    (tester) async {
      for (final size in const <Size>[Size(360, 260), Size(160, 220)]) {
        final homeManager = BodockModuleManager();
        addTearDown(homeManager.dispose);

        final item = LauncherItem(
          id: 702,
          title: 'CloudDock',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          spanX: 4,
          spanY: 3,
          url: 'widget://bodock_cloud_storage',
          packageName: 'widget.bodock_cloud_storage',
          colorValue: 0xFF2563EB,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: WebWidgetCard(
                    item: item,
                    settings: const LauncherVisualSettings(),
                    isResizing: false,
                    onOpen: () {},
                    onSecondaryTap: null,
                    onResizeDelta: (_, _) {},
                    onExitResize: () {},
                    now: DateTime(2026, 12, 23, 10, 0, 0),
                    manager: homeManager,
                  ),
                ),
              ),
            ),
          ),
        );
        // Let initial post-frame ensureCloudSessionStarted finish or settle.
        await tester.pump(const Duration(milliseconds: 50));

        // Wait until not creating so we test a clean user tap.
        // Force a fresh idle state if initial HTTP is still pending in test env.
        final btnFinder = find.byKey(const Key('clouddock_qr_refresh_button'));
        expect(btnFinder, findsOneWidget);
        final rect = tester.getRect(btnFinder);
        expect(rect.height, greaterThanOrEqualTo(30.0));

        // Ensure initial kickstart has completed so we verify a clean 1st tap.
        await tester.pump(const Duration(milliseconds: 50));
        final beforeSid = homeManager.cloudSessionId;
        final beforeUrl = homeManager.cloudQrUrl;
        expect(homeManager.cloudCreatingQr, isFalse);

        // Single tap on 'QR 새로고침' must trigger refreshCloudQrSession on the 1st tap.
        await tester.tap(btnFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(homeManager.cloudSessionId, isNotNull);
        expect(homeManager.cloudSessionId, isNot(equals(beforeSid)));
        expect(homeManager.cloudQrUrl, isNot(equals(beforeUrl)));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );
}
