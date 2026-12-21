import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_tools/main.dart';
import 'package:bodock_tools/services/deep_link_service.dart';
import 'package:bodock_tools/services/pc_sync_service.dart';
import 'package:bodock_tools/services/tray_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('3.4 bodock_tools desktop convenience services', () {
    test('BodockDeepLinkService parses boardest:// and bodock:// URIs', () {
      final oauth = BodockDeepLinkService.parse(
        'boardest://oauth?accessToken=abc&refreshToken=rt_1',
      );
      expect(oauth, isNotNull);
      expect(oauth!.scheme, 'boardest');
      expect(oauth.targetModuleId, 'mod-cloud');
      expect(oauth.action, 'oauth');
      expect(oauth.params['refreshToken'], 'rt_1');

      final mealCall = BodockDeepLinkService.parse(
        'boardest://mealcall?grade=2&classNo=3',
      );
      expect(mealCall, isNotNull);
      expect(mealCall!.targetModuleId, 'mod-mealcall-teacher');
      expect(mealCall.params['grade'], '2');

      final native = BodockDeepLinkService.parse('bodock://mod-clock');
      expect(native, isNotNull);
      expect(native!.scheme, 'bodock');
      expect(native.targetModuleId, 'mod-clock');

      expect(BodockDeepLinkService.parse('https://example.com'), isNull);
      expect(
        BodockDeepLinkService.parse(BodockDomains.loginPortalFallbackUrl),
        isNull,
      );
      expect(
        BodockDeepLinkService.parse('https://bodock-login.web.app'),
        isNull,
      );
    });

    test('aligns desktop login URL to login.bodock.753210.xyz via BodockDomains', () {
      expect(
        BodockDomains.loginPortalFallbackUrl,
        'https://login.bodock.753210.xyz',
      );
      final mainFile = File('lib/main.dart').existsSync()
          ? File('lib/main.dart')
          : File('apps/bodock_tools/lib/main.dart');
      final mainSource = mainFile.readAsStringSync();
      expect(mainSource, isNot(contains('bodock-login.web.app')));
      expect(
        mainSource,
        contains('loginPortalBaseUrl: BodockDomains.loginPortalFallbackUrl'),
      );
    });

    test('PcSyncService classifies syncable extensions and Drive target folders', () {
      expect(PcSyncService.isSyncableFile('/lessons/math.pdf'), isTrue);
      expect(PcSyncService.isSyncableFile('/lessons/slides.pptx'), isTrue);
      expect(PcSyncService.isSyncableFile('/lessons/notice.hwpx'), isTrue);
      expect(PcSyncService.isSyncableFile('/lessons/book.tbp'), isTrue);
      expect(PcSyncService.isSyncableFile('/lessons/notes.pen'), isTrue);
      expect(PcSyncService.isSyncableFile('/lessons/temp.tmp'), isFalse);

      expect(PcSyncService.targetDriveFolderFor('book.tbp'), 'bst-textbookpro');
      expect(PcSyncService.targetDriveFolderFor('notes.pen'), 'bst-pen');
      expect(PcSyncService.targetDriveFolderFor('math.pdf'), 'bst-save');
    });

    test('BodockTrayService persists resident preferences and dispatches actions', () async {
      final tray = BodockTrayService();
      addTearDown(tray.dispose);

      BodockTrayAction? received;
      await tray.initialize(onAction: (a) => received = a);
      expect(tray.residentEnabled, isTrue);

      await tray.setResidentEnabled(false);
      expect(tray.residentEnabled, isFalse);

      tray.triggerAction(BodockTrayAction.hideToTray);
      expect(tray.isHiddenInTray, isTrue);
      expect(received, BodockTrayAction.hideToTray);

      tray.triggerAction(BodockTrayAction.showWindow);
      expect(tray.isHiddenInTray, isFalse);
      expect(received, BodockTrayAction.showWindow);
    });

    testWidgets(
      'BodockDesktopConvenienceCard renders cleanly and toggles tray residency',
      (tester) async {
        final pcSync = PcSyncService();
        final tray = BodockTrayService();
        addTearDown(pcSync.dispose);
        addTearDown(tray.dispose);

        await pcSync.load();
        await tray.initialize();
        expect(tray.residentEnabled, isTrue);

        var syncTapped = false;
        var consoleTapped = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: 960,
                  child: BodockDesktopConvenienceCard(
                    pcSyncService: pcSync,
                    trayService: tray,
                    deepLinkRegistered: true,
                    onSyncNow: () => syncTapped = true,
                    onOpenTeacherWebConsole: () => consoleTapped = true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('데스크톱 교사 편의 도구'), findsOneWidget);
        expect(find.text('PC 폴더 동기화'), findsOneWidget);
        expect(find.text('즉시 동기화'), findsOneWidget);
        expect(find.text('시스템 트레이 상주'), findsOneWidget);
        expect(find.text('boardest:// 프로토콜'), findsOneWidget);
        expect(find.text('등록됨'), findsOneWidget);
        expect(find.text('Bodock-Teacher.web.app 웹 콘솔'), findsOneWidget);

        final traySwitch = find.byKey(const Key('bodock_tray_resident_switch'));
        expect(traySwitch, findsOneWidget);
        expect(tester.widget<Switch>(traySwitch).value, isTrue);

        await tester.tap(traySwitch);
        await tester.pumpAndSettle();
        expect(tray.residentEnabled, isFalse);
        expect(tester.widget<Switch>(traySwitch).value, isFalse);
        expect(find.textContaining('상주 비활성'), findsOneWidget);

        await tester.tap(traySwitch);
        await tester.pumpAndSettle();
        expect(tray.residentEnabled, isTrue);
        expect(tester.widget<Switch>(traySwitch).value, isTrue);
        expect(find.textContaining('상주 활성'), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_pc_sync_now_button')));
        await tester.tap(
          find.byKey(const Key('bodock_teacher_web_console_button')),
        );
        await tester.pump();

        expect(syncTapped, isTrue);
        expect(consoleTapped, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
