import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Track Z-1 Korean font fallback & offline bundle', () {
    test('bodockThemeData sets bundled Korean fontFamily and fallback', () {
      final theme = bodockThemeData();
      expect(theme.textTheme.bodyMedium?.fontFamily, bodockKoreanFontFamily);
      expect(
        theme.textTheme.bodyMedium?.fontFamilyFallback,
        contains(bodockKoreanFontFamily),
      );
      expect(
        BodockTextStyles.body.fontFamily,
        bodockKoreanFontFamily,
      );
      expect(
        BodockTextStyles.title.fontFamilyFallback,
        contains('SiwonhanSeolreim'),
      );
    });

    test('bundled NotoSansKR-Regular.otf asset exists and is non-empty', () {
      final fontFile = File('assets/fonts/NotoSansKR-Regular.otf');
      expect(fontFile.existsSync(), isTrue);
      expect(fontFile.lengthSync(), greaterThan(500 * 1024));
    });
  });

  group('Track Z-2 runtime role switching', () {
    test('switchUserRole toggles class <-> teacher without losing state', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      expect(manager.userRole, 'class');
      await manager.switchUserRole('teacher');
      expect(manager.userRole, 'teacher');
      await manager.switchUserRole('class');
      expect(manager.userRole, 'class');
      await manager.switchUserRole('invalid-role');
      expect(manager.userRole, 'class');
    });
  });
}
