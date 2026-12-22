import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Fix 2 — Teacher default role resolution via BodockDomains & BodockModuleManager', () {
    test('BodockDomains.isTeacherDefaultHost matches all 3 teacher hosts case-insensitively', () {
      expect(BodockDomains.isTeacherDefaultHost('teach.753210.xyz'), isTrue);
      expect(BodockDomains.isTeacherDefaultHost('TEACH.753210.XYZ'), isTrue);
      expect(BodockDomains.isTeacherDefaultHost('bodock-teacher.web.app'), isTrue);
      expect(BodockDomains.isTeacherDefaultHost('teacher.fast.bodock.753210.xyz'), isTrue);

      expect(BodockDomains.isTeacherDefaultHost('fast.bodock.753210.xyz'), isFalse);
      expect(BodockDomains.isTeacherDefaultHost('bodock.753210.xyz'), isFalse);
      expect(BodockDomains.isTeacherDefaultHost(''), isFalse);
    });

    test('BodockDomains.resolveDefaultRoleForUri honors teacher hosts and ?role= query param', () {
      expect(
        BodockDomains.resolveDefaultRoleForUri(Uri.parse('https://teach.753210.xyz/')),
        'teacher',
      );
      expect(
        BodockDomains.resolveDefaultRoleForUri(Uri.parse('https://bodock-teacher.web.app/')),
        'teacher',
      );
      expect(
        BodockDomains.resolveDefaultRoleForUri(Uri.parse('https://teacher.fast.bodock.753210.xyz/')),
        'teacher',
      );
      expect(
        BodockDomains.resolveDefaultRoleForUri(Uri.parse('https://fast.bodock.753210.xyz/?role=teacher')),
        'teacher',
      );
      expect(
        BodockDomains.resolveDefaultRoleForUri(Uri.parse('https://fast.bodock.753210.xyz/')),
        'class',
      );
      expect(
        BodockDomains.resolveDefaultRoleForUri(Uri.parse('https://teach.753210.xyz/?role=class')),
        'class',
      );
    });

    test('BodockModuleManager.resolveInitialRole resolves teacher on web and defaults to class on non-web', () {
      expect(
        BodockModuleManager.resolveInitialRole(
          uri: Uri.parse('https://teach.753210.xyz/'),
          isWeb: true,
        ),
        'teacher',
      );
      expect(
        BodockModuleManager.resolveInitialRole(
          uri: Uri.parse('https://bodock-teacher.web.app/'),
          isWeb: true,
        ),
        'teacher',
      );
      expect(
        BodockModuleManager.resolveInitialRole(
          uri: Uri.parse('https://teacher.fast.bodock.753210.xyz/'),
          isWeb: true,
        ),
        'teacher',
      );
      expect(
        BodockModuleManager.resolveInitialRole(
          uri: Uri.parse('https://fast.bodock.753210.xyz/?role=teacher'),
          isWeb: true,
        ),
        'teacher',
      );
      expect(
        BodockModuleManager.resolveInitialRole(
          uri: Uri.parse('https://fast.bodock.753210.xyz/'),
          isWeb: true,
        ),
        'class',
      );
      expect(
        BodockModuleManager.resolveInitialRole(
          uri: Uri.parse('https://teach.753210.xyz/'),
          isWeb: false,
        ),
        'class',
      );
    });

    test('BodockModuleManager preserves teacher initialUserRole across fresh loadLocalState and resetOobe', () async {
      final manager = BodockModuleManager(
        initialUserRole: BodockModuleManager.resolveInitialRole(
          uri: Uri.parse('https://teach.753210.xyz/'),
          isWeb: true,
        ),
      );
      addTearDown(manager.dispose);

      expect(manager.userRole, 'teacher');
      await manager.loadLocalState();
      expect(manager.userRole, 'teacher');
      await manager.resetOobe();
      expect(manager.userRole, 'teacher');
    });

    testWidgets('BodockOobeFallback pre-selects teacher role when initialized from teacher host', (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final manager = BodockModuleManager(
        initialUserRole: BodockModuleManager.resolveInitialRole(
          uri: Uri.parse('https://teach.753210.xyz/'),
          isWeb: true,
        ),
      );
      addTearDown(manager.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockOobeFallback(
              manager: manager,
              presetId: manager.userRole,
              title: 'Bo-dock',
              onReady: () {},
              skipRemoteBootstrap: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('교사 모드로 계속'), findsOneWidget);
    });
  });
}
