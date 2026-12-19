import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kTestTbpUrl =
    'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Track 4: Cloud TBP link serialization & E2E flow', () {
    test('BodockTbpLink validates URL and round-trips .tbp JSON', () {
      expect(BodockTbpLink.isValidTbpUrl(_kTestTbpUrl), isTrue);
      expect(BodockTbpLink.isValidTbpUrl('javascript:alert(1)'), isFalse);

      const link = BodockTbpLink(
        id: 'tbp_jihak_kor2_1',
        title: '중2 국어 2-1',
        url: _kTestTbpUrl,
        createdAtMs: 1734567890000,
      );
      expect(link.fileName, '중2 국어 2-1.tbp');

      final parsed = BodockTbpLink.fromTbpJsonString(
        link.toTbpJsonString(),
        fallbackId: link.id,
      );
      expect(parsed, isNotNull);
      expect(parsed!.title, '중2 국어 2-1');
      expect(parsed.url, _kTestTbpUrl);
    });

    testWidgets(
      'Teacher adds TBP link -> saved via sys-cloud -> Classroom CloudDock opens live TBP viewer with embed surface and external-open action',
      (tester) async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        const cloudMod = BodockModuleManifest(
          id: 'mod-cloud',
          name: 'CloudDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'cloud.flutter.BDM',
        );

        tester.view.physicalSize = const Size(1280, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(
                manager: manager,
                module: cloudMod,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final addBtn = find.byKey(const Key('bodock_cloud_add_tbp_button'));
        expect(addBtn, findsOneWidget);
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bodock_add_tbp_dialog')), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_title_input')),
          '지학사 중2 국어 2-1',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_url_input')),
          _kTestTbpUrl,
        );
        await tester.tap(find.byKey(const Key('bodock_tbp_save_button')));
        await tester.pumpAndSettle();

        expect(find.text('지학사 중2 국어 2-1.tbp'), findsOneWidget);
        await tester.tap(find.text('지학사 중2 국어 2-1.tbp'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bodock_tbp_viewer_dialog')), findsOneWidget);
        expect(find.byKey(const Key('bodock_tbp_viewer_surface')), findsOneWidget);
        expect(find.byType(BodockNativeWebView), findsOneWidget);
        expect(find.byKey(const Key('bodock_tbp_viewer_url')), findsOneWidget);
        expect(find.text(_kTestTbpUrl), findsOneWidget);
        expect(
          find.byKey(const Key('bodock_tbp_open_external_button')),
          findsOneWidget,
        );
        expect(find.text('브라우저에서 열기'), findsOneWidget);
      },
    );
  });
}
