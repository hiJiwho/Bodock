import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Track 1: Standalone HTML modules & direct module link routing', () {
    test('Meal/MealCall and MsgDock resolve to standalone HTML URLs', () {
      expect(
        bodockStandaloneHtmlModuleUrl('meal'),
        'https://bodock.web.app/web-modules/meal/',
      );
      expect(
        bodockStandaloneHtmlModuleUrl('mod-mealcalldock-teacher'),
        'https://bodock.web.app/web-modules/meal/',
      );
      expect(
        bodockStandaloneHtmlModuleUrl('class-msg'),
        'https://bodock.web.app/web-modules/msgdock/',
      );
      expect(
        bodockStandaloneHtmlModuleUrl('mod-msgdock-teacher'),
        'https://bodock.web.app/web-modules/msgdock/',
      );
      expect(bodockStandaloneHtmlModuleUrl('timetable'), isNull);
      expect(bodockStandaloneHtmlModuleUrl('clock'), isNull);
    });

    test('Direct module links branch properly: Meal/Msg -> HTML, System -> empty, General -> bodock-class-753210.web.app', () {
      expect(
        bodockResolveDirectModuleLink('meal-call'),
        'https://bodock.web.app/web-modules/meal/',
      );
      expect(
        bodockResolveDirectModuleLink('msgdock'),
        'https://bodock.web.app/web-modules/msgdock/',
      );
      expect(
        bodockResolveDirectModuleLink('timetable'),
        'https://bodock-class-753210.web.app/?module=timetable',
      );
      expect(
        bodockResolveDirectModuleLink('mod-clock'),
        'https://bodock-class-753210.web.app/?module=clock',
      );
      expect(bodockResolveDirectModuleLink('oobe'), isEmpty);
      expect(bodockResolveDirectModuleLink('sys-rtdb'), isEmpty);
      expect(bodockResolveDirectModuleLink('webview'), isEmpty);
    });

    test('System modules are pure Dart / API-only and never resolve to *.sys.mod.bodock.753210.xyz', () {
      const sysModules = <String>[
        'oobe',
        'sys-oobe',
        'sys-rtdb',
        'sys-auth',
        'webview',
        'sys-webview',
        'sys-storage',
        'store',
      ];
      for (final id in sysModules) {
        expect(bodockIsSystemApiOnlyModule(id), isTrue, reason: '$id should be API-only');
        final manifest = BodockModuleManifest(
          id: id,
          name: id,
          version: '1.0.0',
          layer: BodockLayer.sysmod,
          entry: 'logic.js',
          webUrl: 'https://$id.sys.mod.bodock.753210.xyz',
        );
        expect(manifest.resolveWebModuleUrl(), isEmpty,
            reason: '$id must not expose a *.sys.mod webUrl');
        expect(
          bodockWebModulePopupUrl(id, isSystemModule: true),
          isEmpty,
          reason: '$id must not route to *.sys.mod popup URL',
        );
      }
    });

    test('Embedded Meal/MsgDock inside Bo-dock stays on bodock-class-753210.web.app/Flutter; non-embed uses standalone HTML', () {
      const mealMod = BodockModuleManifest(
        id: 'meal-call',
        name: 'MealCallDock',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        entry: 'meal.flutter.BDM',
      );
      expect(
        mealMod.resolveWebModuleUrl(embed: false),
        'https://bodock.web.app/web-modules/meal/',
      );
      expect(
        mealMod.resolveWebModuleUrl(embed: true),
        contains('bodock-class-753210.web.app'),
      );
    });
  });
}
