import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BodockModuleManager.isNewerVersion', () {
    test('compares semantic versions accurately', () {
      expect(BodockModuleManager.isNewerVersion('1.0.1', '1.0.0'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.1.0', '1.0.9'), isTrue);
      expect(BodockModuleManager.isNewerVersion('2.0.0', '1.9.9'), isTrue);
      expect(BodockModuleManager.isNewerVersion('v1.2.0', '1.1.9'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0', '1.0.0-beta'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0+2', '1.0.0+1'), isTrue);

      expect(BodockModuleManager.isNewerVersion('1.0.0', '1.0.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion('1.0.0', '1.0.1'), isFalse);
      expect(BodockModuleManager.isNewerVersion('1.0.0-beta', '1.0.0'), isFalse);
    });
  });

  group('Required Layer 1A system modules & built-in IPC services', () {
    test('defines all 11 required Layer 1A system modules including sys-hwp', () {
      expect(
        BodockModuleManager.requiredSystemModuleIds,
        containsAll([
          'sys-store',
          'sys-auth',
          'sys-rtdb',
          'sys-drive',
          'sys-neis',
          'sys-school',
          'sys-pdf',
          'sys-tbp',
          'sys-ppt-overlay',
          'sys-hwp',
          'second-layer',
        ]),
      );
      expect(BodockModuleManager.requiredSystemModuleIds.length, 11);
    });

    test('registers all 10 system IPC services including sys-hwp immediately', () async {
      final opened = <String>[];
      final manager = BodockModuleManager(
        syscalls: BodockSyscalls(
          onOpenModule: (moduleId, params) async {
            opened.add(moduleId);
          },
        ),
      );

      const expectedServices = [
        'sys-neis',
        'sys-rtdb',
        'sys-auth',
        'sys-drive',
        'sys-school',
        'sys-pdf',
        'sys-tbp',
        'sys-ppt-overlay',
        'sys-hwp',
        'sys-store',
      ];

      for (final svc in expectedServices) {
        expect(
          manager.syscalls.hasService(svc),
          isTrue,
          reason: 'Expected IPC service $svc to be registered',
        );
      }

      // Verify working fallback/live handlers for each service
      final meal = await manager.syscalls.ipcCall('sys-neis', 'getMeal');
      expect(meal['dishes'], isA<List>());

      final otp = await manager.syscalls.ipcCall('sys-auth', 'encodeOtp', {
        'cloudId': '07',
        'totp': '4821',
      });
      expect((otp['code'] as String).length, 6);
      final decoded = await manager.syscalls.ipcCall('sys-auth', 'decodeOtp', {
        'code': otp['code'],
      });
      expect(decoded['cloudId'], '07');
      expect(decoded['totp'], '4821');

      final folders =
          await manager.syscalls.ipcCall('sys-drive', 'ensureStandardFolders');
      expect(folders['ok'], isTrue);

      final school = await manager.syscalls.ipcCall('sys-school', 'getProfile');
      expect(school['schoolName'], isNotEmpty);

      final pdf = await manager.syscalls.ipcCall('sys-pdf', 'openPdf');
      expect(pdf['ok'], isTrue);
      expect(opened, contains('second-layer'));

      final hwp = await manager.syscalls.ipcCall('sys-hwp', 'openHwp');
      expect(hwp['ok'], isTrue);

      final tbp = await manager.syscalls.ipcCall('sys-tbp', 'listTextbooks');
      expect(tbp['files'], isA<List>());

      final overlayStart =
          await manager.syscalls.ipcCall('sys-ppt-overlay', 'startOverlay');
      expect(overlayStart['overlayActive'], isTrue);
      final overlayStop =
          await manager.syscalls.ipcCall('sys-ppt-overlay', 'stopOverlay');
      expect(overlayStop['overlayActive'], isFalse);

      final installed =
          await manager.syscalls.ipcCall('sys-store', 'listInstalled');
      expect(installed, isA<List>());
    });

    test('disables student role and registers split & teacher RTDB sync modules', () {
      final manager = BodockModuleManager();
      expect(BodockModuleManager.activeRoles, ['teacher', 'class']);
      expect(BodockModuleManager.validRoles, isNot(contains('student')));

      final ids = manager.allCatalogModules.map((m) => m.id).toSet();
      expect(ids, isNot(contains('mod-student')));
      expect(ids, isNot(contains('mod-timetable-student')));
      expect(ids, isNot(contains('mod-filesdock')));
      expect(
        ids,
        containsAll([
          'mod-clock',
          'mod-timetable',
          'mod-meal',
          'mod-cloud',
          'mod-assessment',
          'mod-pendock',
          'mod-randomdock',
          'mod-teacher',
          'mod-mealcall-teacher',
          'mod-msgdock-teacher',
          'sys-hwp',
        ]),
      );
      final builtInIds =
          BodockModuleManager.builtInCatalogModules.map((m) => m.id).toSet();
      expect(
        builtInIds,
        containsAll(['mod-filesdock', 'mod-assessment-teacher']),
      );

      expect(bodockDisplayName('mod-clock'), 'ClockDock');
      expect(bodockDisplayName('mod-meal'), 'EatDock');
      expect(bodockDisplayName('mod-cloud'), 'CloudDock');
      expect(bodockDisplayName('mod-assessment'), 'TaskDock');
      expect(bodockDisplayName('mod-pendock'), 'PenDock');
      expect(bodockDisplayName('mod-randomdock'), 'RandomDock');
      expect(bodockDisplayName('mod-filesdock'), 'FilesDock');
      expect(bodockDisplayName('mod-mealcall-teacher'), 'MealCallDock');
      expect(bodockDisplayName('mod-msgdock-teacher'), 'MsgDock');
    });

    testWidgets('second-layer renders gracefully in widget test without external browser crash',
        (tester) async {
      final manager = BodockModuleManager();
      const mod = BodockModuleManifest(
        id: 'second-layer',
        name: 'WebDock',
        version: '2.0.0',
        layer: BodockLayer.sysmod,
        entry: 'logic.js',
        url: 'https://clouddock.web.app/connect',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockRfwView(
              manager: manager,
              module: mod,
              initialParams: const {
                'url': 'https://clouddock.web.app/connect',
                'title': 'CloudDock Web',
                'moduleId': 'second-layer',
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('webview.sys.BDM'), findsOneWidget);
      expect(find.text('다시 시도'), findsOneWidget);
    });
  });
}
