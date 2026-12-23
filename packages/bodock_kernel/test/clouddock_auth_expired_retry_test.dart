import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _AuthExpiredTestManager extends BodockModuleManager {
  _AuthExpiredTestManager({required this.onRelogin});

  final Future<BodockTeacherAuthResult> Function(_AuthExpiredTestManager mgr)
      onRelogin;

  bool connectedOverride = true;
  int disconnectCalls = 0;
  int reloginCalls = 0;

  @override
  bool get cloudConnected => connectedOverride;

  @override
  String get teacherEmail => connectedOverride ? 'teacher@school.kr' : '';

  @override
  Future<void> disconnectCloudSession() async {
    disconnectCalls++;
    connectedOverride = false;
    notifyListeners();
  }

  @override
  Future<BodockTeacherAuthResult> startTeacherGoogleLogin({
    String? loginPortalBaseUrl,
    Duration timeout = const Duration(minutes: 2),
  }) async {
    reloginCalls++;
    return onRelogin(this);
  }
}

void main() {
  group('CloudDock auth-expired retry recovery (Y-2)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    const cloudManifest = BodockModuleManifest(
      id: 'mod-clouddock',
      name: 'CloudDock',
      version: '2.0.0',
      layer: BodockLayer.firstmod,
      entry: 'package:cloud/main.dart',
    );

    testWidgets(
      'clicking retry on auth-expired clears stale session, re-authenticates, and reloads Drive files',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var driveCalls = 0;
        var sessionValid = false;

        final manager = _AuthExpiredTestManager(
          onRelogin: (mgr) async {
            sessionValid = true;
            mgr.connectedOverride = true;
            mgr.notifyListeners();
            return const BodockTeacherAuthResult(
              success: true,
              email: 'teacher@school.kr',
            );
          },
        );
        addTearDown(manager.dispose);

        manager.syscalls.registerService('sys-drive', (method, params) async {
          if (method == 'listFiles') {
            driveCalls++;
            if (!sessionValid) {
              return <String, dynamic>{
                'ok': false,
                'origin': 'auth-expired',
                'files': const <Map<String, dynamic>>[],
                'error': 'Google Drive 인증 세션이 만료되었습니다. 다시 로그인해 주세요.',
              };
            }
            return <String, dynamic>{
              'ok': true,
              'origin': 'drive',
              'files': const <Map<String, dynamic>>[
                {
                  'id': 'f_1',
                  'name': '복구된_수업자료.pdf',
                  'mimeType': 'application/pdf',
                },
              ],
            };
          }
          return const {'ok': true};
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                module: cloudManifest,
                manager: manager,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(driveCalls, 1);
        expect(find.textContaining('세션이 만료되었습니다'), findsWidgets);
        expect(
          find.byKey(const Key('bodock_sanitized_retry_button')),
          findsOneWidget,
        );

        // Tap [다시 시도] -> clears expired session, invokes re-login, reloads Drive files.
        await tester.tap(find.byKey(const Key('bodock_sanitized_retry_button')));
        await tester.pumpAndSettle();

        expect(manager.disconnectCalls, 1);
        expect(manager.reloginCalls, 1);
        expect(driveCalls, greaterThanOrEqualTo(2));
        expect(find.text('복구된_수업자료.pdf'), findsOneWidget);
      },
    );

    testWidgets(
      'clicking retry on auth-expired resets to disconnected login state when re-login is cancelled',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final manager = _AuthExpiredTestManager(
          onRelogin: (_) async => const BodockTeacherAuthResult(
            success: false,
            error: 'Google 로그인이 취소되었습니다.',
          ),
        );
        addTearDown(manager.dispose);

        manager.syscalls.registerService('sys-drive', (method, params) async {
          if (method == 'listFiles') {
            return <String, dynamic>{
              'ok': false,
              'origin': 'auth-expired',
              'files': const <Map<String, dynamic>>[],
              'error': 'Google Drive 인증 세션이 만료되었습니다.',
            };
          }
          return const {'ok': true};
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockIntegratedModuleView(
                module: cloudManifest,
                manager: manager,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('bodock_sanitized_retry_button')));
        await tester.pumpAndSettle();

        expect(manager.disconnectCalls, 1);
        expect(manager.reloginCalls, 1);
        // Stale session cleared -> login button is available again.
        expect(find.text('Google 계정 로그인'), findsOneWidget);
      },
    );
  });
}
