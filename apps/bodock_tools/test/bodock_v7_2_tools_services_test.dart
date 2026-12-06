import 'package:bodock_tools/services/deep_link_service.dart';
import 'package:bodock_tools/services/pc_sync_service.dart';
import 'package:bodock_tools/services/tray_service.dart';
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
  });
}
