import 'package:bodock_class/services/deep_link_service.dart';
import 'package:bodock_class/theme/boardest_theme.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Track Z-1 BoardestTokens Korean fallback', () {
    test('BoardestTokens.dark includes bundled Korean font fallback', () {
      final theme = BoardestTokens.dark;
      expect(theme.textTheme.bodyMedium?.fontFamily, BoardestTokens.fontFamily);
      expect(
        theme.textTheme.bodyMedium?.fontFamilyFallback,
        contains(bodockKoreanFontFamily),
      );
    });
  });

  group('Track Z-2 DeepLinkService role & CLI arg handling', () {
    test('extractInitialDeepLinkArg finds bodock:// and boardest:// URIs', () {
      expect(
        BodockDeepLinkService.extractInitialDeepLinkArg([
          '--flag',
          'bodock://open/clock?tab=1',
        ]),
        'bodock://open/clock?tab=1',
      );
      expect(
        BodockDeepLinkService.extractInitialDeepLinkArg([
          'boardest://meal',
        ]),
        'boardest://meal',
      );
      expect(
        BodockDeepLinkService.extractInitialDeepLinkArg(['--only-flag']),
        isNull,
      );
    });

    test('resolveTargetModule blocks teacher-only modules in class role', () {
      final teacherRoute = BodockDeepLinkService.parse('bodock://teacher')!;
      expect(
        BodockDeepLinkService.resolveTargetModule(
          teacherRoute,
          userRole: 'class',
        ),
        isNull,
      );
      expect(
        BodockDeepLinkService.resolveTargetModule(
          teacherRoute,
          userRole: 'teacher',
        ),
        'mod-teacher',
      );

      final clockRoute = BodockDeepLinkService.parse('bodock://clock')!;
      expect(
        BodockDeepLinkService.resolveTargetModule(
          clockRoute,
          userRole: 'class',
        ),
        'mod-clock',
      );
    });
  });
}
