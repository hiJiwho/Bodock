import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/hosting/bdo/index.html').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  group('BDK-R10-05: hosting/bdo rejects legacy query-param OAuth tokens', () {
    final html =
        File('${repoRoot.path}/hosting/bdo/index.html').readAsStringSync();

    test('accepts OAuth tokens only from hash fragment and warns on query tokens', () {
      expect(html, contains('const hasLegacyQueryToken ='));
      expect(
        html,
        contains(
          'Deprecated query-param OAuth token ignored; use URL hash fragment (#token=...).',
        ),
      );
      expect(
        html,
        isNot(
          contains(
            "h.get('token') || h.get('accessToken') || h.get('access_token') || p.get('token')",
          ),
        ),
      );
      expect(html, contains("history.replaceState({}, '', location.pathname);"));
    });
  });

  group('BDK-R10-06: BodockAbSlotStore.removeModule logs failures', () {
    final src = File(
      '${repoRoot.path}/packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart',
    ).readAsStringSync();

    test('logs slot delete and _persistIndex errors via debugPrint', () {
      expect(src, contains('Failed to delete slot'));
      expect(src, contains('Failed to delete legacy slot'));
      expect(src, contains('Failed to persist index after removeModule'));
    });
  });

  group('BDK-R10-07 & R10-08: teacher web refreshToken rotation & logging', () {
    final teacherMain = File(
      '${repoRoot.path}/apps/bodock_teacher_web/lib/main.dart',
    ).readAsStringSync();
    final assessmentScreen = File(
      '${repoRoot.path}/apps/bodock_teacher_web/lib/screens/assessment_notice_screen.dart',
    ).readAsStringSync();
    final boteachMain =
        File('${repoRoot.path}/apps/boteach/lib/main.dart').readAsStringSync();

    test('persists rotated refreshToken and idToken on refreshAuthToken', () {
      expect(teacherMain, contains('var activeIdToken ='));
      expect(teacherMain, contains('var activeRefreshToken ='));
      expect(teacherMain, contains('Future<void> persistProfile()'));
      expect(teacherMain, contains('activeRefreshToken = newRefreshToken;'));
      expect(teacherMain, contains('await persistProfile();'));
      expect(teacherMain, contains('[TeacherWeb] Token refresh failed:'));
    });

    test('replaces empty catch blocks with debugPrint logging', () {
      expect(teacherMain, contains('[TeacherWeb] Failed to load SharedPreferences:'));
      expect(teacherMain, contains('[TeacherWeb] Failed to parse stored profile:'));
      expect(assessmentScreen, contains('[AssessmentNotice] Failed to load cached data:'));
      expect(assessmentScreen, contains('[AssessmentNotice] Failed to save cached data:'));
      expect(boteachMain, contains('[Bo-teach] Failed to persist pinned modules:'));
      expect(boteachMain, contains('[Bo-teach] Failed to refresh teacher session:'));
      expect(boteachMain, contains('[Bo-teach] Failed to refresh online classrooms:'));
    });
  });
}
