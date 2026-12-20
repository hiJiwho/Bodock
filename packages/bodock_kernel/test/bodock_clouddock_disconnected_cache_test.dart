import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ToggleableCloudManager extends BodockModuleManager {
  _ToggleableCloudManager({
    this.connected = false,
    this.email = '',
    this.driveToken = '',
  });

  bool connected;
  String email;
  String driveToken;

  @override
  bool get cloudConnected => connected;

  @override
  String get teacherEmail => email;

  @override
  String get teacherDriveToken => driveToken;

  void setConnection({
    required bool isConnected,
    String nextEmail = '',
    String nextToken = '',
  }) {
    connected = isConnected;
    email = nextEmail;
    driveToken = nextToken;
    notifyListeners();
  }
}

const BodockModuleManifest _kCloudMod = BodockModuleManifest(
  id: 'mod-cloud',
  name: 'CloudDock',
  version: '2.0.0',
  layer: BodockLayer.firstmod,
  entry: 'cloud.flutter.BDM',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Defect #5: DriveManager / CloudDock disconnected cache gating', () {
    testWidgets(
      'disconnected state hides previously cached Kor2-1.tbp and shows sync-after-connect notice',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);



        // Stale email without Drive token -> disconnected.
        final manager = _ToggleableCloudManager(
          connected: false,
          email: 'teacher@school.kr',
          driveToken: '',
        );
        addTearDown(manager.dispose);

        var listCalls = 0;
        manager.syscalls.registerService('sys-drive', (method, params) async {
          if (method == 'listFiles') {
            listCalls++;
            return <String, dynamic>{
              'ok': true,
              'origin': 'local-fallback',
              'files': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'cached_kor2_1',
                  'name': 'Kor2-1.tbp',
                  'mimeType': 'application/vnd.bodock.tbp',
                },
              ],
            };
          }
          return <String, dynamic>{'ok': true};
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                manager: manager,
                module: _kCloudMod,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(listCalls, 0);
        expect(find.text('Kor2-1.tbp'), findsNothing);
        expect(find.byKey(const Key('bodock_cloud_empty_state')), findsOneWidget);
        expect(find.text('Google 계정 연결이 필요합니다.'), findsOneWidget);
        expect(find.textContaining('연결 후 동기화'), findsOneWidget);

        // Once connected, Drive files refresh and display normally.
        manager.setConnection(
          isConnected: true,
          nextEmail: 'teacher@school.kr',
          nextToken: 'tok_valid',
        );
        await tester.pumpAndSettle();

        expect(listCalls, greaterThanOrEqualTo(1));
        expect(find.text('Kor2-1.tbp'), findsOneWidget);

        // Disconnecting clears previously synced Drive files again.
        manager.setConnection(isConnected: false);
        await tester.pumpAndSettle();

        expect(find.text('Kor2-1.tbp'), findsNothing);
        expect(find.byKey(const Key('bodock_cloud_empty_state')), findsOneWidget);
      },
    );
  });
}
