import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('bodockNormalizeNativeModuleId', () {
    test('trims, lowercases, and strips leading prefixes and role suffixes', () {
      expect(bodockNormalizeNativeModuleId('timetable'), 'timetable');
      expect(bodockNormalizeNativeModuleId('mod-timetable'), 'timetable');
      expect(bodockNormalizeNativeModuleId('sys-timetable'), 'timetable');
      expect(bodockNormalizeNativeModuleId('first-timetable'), 'timetable');
      expect(bodockNormalizeNativeModuleId('timetabledock'), 'timetabledock');
      expect(bodockNormalizeNativeModuleId('timetable-teacher'), 'timetable');
      expect(bodockNormalizeNativeModuleId('timetable-student'), 'timetable');
      expect(bodockNormalizeNativeModuleId('timetable-class'), 'timetable');
      expect(
        bodockNormalizeNativeModuleId('  MOD-Timetable-Teacher  '),
        'timetable',
      );
      expect(
        bodockNormalizeNativeModuleId('SYS-MealCallDock-Class'),
        'mealcalldock',
      );
      expect(bodockNormalizeNativeModuleId('mod-clock'), 'clock');
    });
  });

  group('bodockIsNativeIntegratedModule', () {
    test('returns true for TimetableDock, ClockDock, and other native-integrated variants', () {
      const nativeCases = <String>[
        'clock',
        'mod-clock',
        'sys-clock',
        'first-clock',
        'clockdock',
        'mod-clockdock',
        'timer',
        'timetable',
        'mod-timetable',
        'sys-timetable',
        'first-timetable',
        'timetabledock',
        'mod-timetabledock',
        'sys-timetabledock',
        'timetable-teacher',
        'timetable-student',
        'timetable-class',
        '  FIRST-TIMETABLE-TEACHER ',
        'assessment',
        'mod-taskdock',
        'meal',
        'eat',
        'sys-eatdock',
        'meal-call',
        'mealcall',
        'eat-call',
        'eatcall',
        'mealcalldock',
        'class-msg',
        'first-class-msg',
        'msgdock',
        'mod-msgdock-teacher',
        'sys-msgdock',
        'teacher',
        'teacherdock',
        'teacher-hub',
        'pendock',
        'pen-dock',
        'board-tools',
        'boardest',
        'whiteboard',
      ];
      for (final id in nativeCases) {
        expect(
          bodockIsNativeIntegratedModule(id),
          isTrue,
          reason: 'Expected $id to be recognized as native-integrated',
        );
      }
    });

    test('returns false for non-native system or third-party modules', () {
      const nonNativeCases = <String>[
        'oobe',
        'sys-oobe',
        'store',
        'sys-store',
        'webview',
        'second-layer',
        'custom-community-mod',
      ];
      for (final id in nonNativeCases) {
        expect(
          bodockIsNativeIntegratedModule(id),
          isFalse,
          reason: 'Expected $id NOT to be recognized as native-integrated',
        );
      }
    });
  });

  group('bodockWebModulePopupUrl', () {
    test('routes timetable, clock, and native-integrated variants to same-origin popup even when isSystemModule is true', () {
      const nativeVariants = <String>[
        'clock',
        'mod-clock',
        'clockdock',
        'timer',
        'mod-timetable',
        'sys-timetable',
        'first-timetable',
        'timetabledock',
        'timetable-teacher',
        'timetable',
        'taskdock',
        'eatdock',
        'mealcalldock',
        'class-msg',
        'mod-msgdock-teacher',
        'teacherdock',
        'pendock',
      ];

      for (final id in nativeVariants) {
        final urlWhenSysTrue = bodockWebModulePopupUrl(
          id,
          isSystemModule: true,
        );
        final urlWhenSysFalse = bodockWebModulePopupUrl(
          id,
          isSystemModule: false,
        );
        final expected =
            '?module=${Uri.encodeComponent(id)}&popup=1&chrome=0';

        expect(
          urlWhenSysTrue,
          expected,
          reason:
              'Native module $id must stay on same-origin popup even when isSystemModule: true',
        );
        expect(
          urlWhenSysTrue.contains('.sys.mod.bodock.753210.xyz'),
          isFalse,
          reason: 'Native module $id must never route to sys.mod host',
        );
        expect(urlWhenSysFalse, expected);
      }
    });

    test('returns empty URL for pure-Dart API-only system modules when isSystemModule is true', () {
      expect(
        bodockWebModulePopupUrl('webview', isSystemModule: true),
        isEmpty,
      );
      expect(
        bodockWebModulePopupUrl('oobe', isSystemModule: true),
        isEmpty,
      );
    });

    test('routes non-native third-party modules to same-origin popup and keeps API-only system modules empty', () {
      expect(
        bodockWebModulePopupUrl('custom-community-mod', isSystemModule: false),
        '?module=custom-community-mod&popup=1&chrome=0',
      );
      expect(
        bodockWebModulePopupUrl('webview', isSystemModule: false),
        isEmpty,
      );
      expect(
        bodockWebModulePopupUrl('oobe', isSystemModule: false),
        isEmpty,
      );
    });
  });
}
