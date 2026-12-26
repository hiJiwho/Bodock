@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib').existsSync() &&
        Directory('${dir.path}/hosting').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();
  String read(String rel) =>
      File('${repoRoot.path}/$rel').readAsStringSync();

  final emptyCatchRe = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');
  final silentCatchRe = RegExp(r'catch\s*\(\s*_\s*\)');

  group('BDK-R50-01 [X14] bodock_module_manager silent catches & QR polling guard', () {
    final src = read(
      'packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
    );

    test('listed silent catches now emit sanitized diagnostics', () {
      for (final tag in <String>[
        'root bootstrap fetchRegistry failed',
        'updateAllModules failed for',
        'sysmod registry refresh failed',
        'store registry refresh failed',
        'bulk update failed for',
        'cloud QR polling transient error',
        'eat_calls ack failed',
      ]) {
        expect(src, contains(tag), reason: 'Missing log tag: $tag');
      }
      expect(src, isNot(contains('catch (_) {\n        // Ignore transient network errors')));
      expect(emptyCatchRe.hasMatch(src), isFalse);
      expect(
        'BodockErrorSanitizer.sanitize('.allMatches(src).length,
        greaterThanOrEqualTo(14),
      );
    });

    test('QR polling guard is acquired before the first await and json is cast safely', () {
      final start = src.indexOf('void _startCloudQrPolling(');
      final end = src.indexOf('Future<void> _handleCloudQrApproved(', start);
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final body = src.substring(start, end);
      final guard = body.indexOf('if (_isCloudPolling) return;');
      final acquire = body.indexOf('_isCloudPolling = true;');
      final firstAwait = body.indexOf('await _computeCurrentSteganoOtp()');
      expect(guard, greaterThanOrEqualTo(0));
      expect(acquire, greaterThan(guard));
      expect(firstAwait, greaterThan(acquire));
      expect(body, contains('if (decoded is! Map) return;'));
      expect(body, contains('Map<String, dynamic>.from(decoded)'));
      // The old order (set the flag after the OTP await) must not remain.
      expect(
        body.contains(
          '        }\n      }\n      _isCloudPolling = true;\n      try {',
        ),
        isFalse,
      );
    });
  });

  group('BDK-R50-02 [X15] bodock_integrated_module_view silent catch cleanup', () {
    final src = read(
      'packages/bodock_kernel/lib/src/ui/bodock_integrated_module_view.dart',
    );

    test('no catch(_) remains and every guarded path logs through the sanitizer', () {
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
      for (final tag in <String>[
        'TeacherHub stats refresh failed',
        'teacher hub sync refresh failed',
        'school data refresh failed',
        'meal call RTDB sync failed',
        'meal call cancel RTDB sync failed',
        'assessments local load failed',
        'room notices load failed',
        'offset meal load failed',
        'offset timetable load failed',
        'message ack fetch failed',
      ]) {
        expect(src, contains(tag), reason: 'Missing log tag: $tag');
      }
      // The JSON probe only swallows FormatException, not arbitrary errors.
      expect(src, contains('} on FormatException {'));
    });

    test('bodockLooksLikeRawJson handles non-JSON text, broken objects, and envelopes', () {
      expect(bodockLooksLikeRawJson('[공지] 안내문'), isFalse);
      expect(bodockLooksLikeRawJson('{not json}'), isFalse);
      expect(bodockLooksLikeRawJson('{ "broken": }'), isFalse);
      expect(bodockLooksLikeRawJson('{a: 1}'), isFalse);
      expect(bodockLooksLikeRawJson('{"ok":true}'), isTrue);
      expect(bodockLooksLikeRawJson('[1,2,3]'), isTrue);
      expect(bodockLooksLikeRawJson('{"error":"boom"}'), isTrue);
      expect(bodockLooksLikeRawJson(''), isFalse);
      expect(bodockLooksLikeRawJson(null), isFalse);
    });

    test('bodockSanitizeDisplayText replaces raw JSON envelopes with the fallback', () {
      expect(
        bodockSanitizeDisplayText('{"error":"boom"}', fallback: '대체 문구'),
        '대체 문구',
      );
      expect(
        bodockSanitizeDisplayText('평범한 안내', fallback: '대체 문구'),
        '평범한 안내',
      );
      expect(
        bodockSanitizeDisplayText('   ', fallback: kBodockDefaultSanitizedFallback),
        kBodockDefaultSanitizedFallback,
      );
    });
  });

  group('BDK-R50-04 [X17] TBP viewer Esc bridge diagnostics & IME guard', () {
    final src = read(
      'packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart',
    );

    test('JS bridge funnels 14 console-only catches through a single diagnostic helper', () {
      expect(src, contains('function escDiag(where, err)'));
      expect(src, contains('bodock_tbp_escape_diag'));
      // The r25 source pin keeps the literal console.debug inside escDiag only.
      expect(
        "console.debug('[tbp-esc] skipped:', err);".allMatches(src).length,
        1,
      );
      expect('escDiag('.allMatches(src).length, greaterThanOrEqualTo(12));
      expect(src, contains("escDiag('post', 'no-host-bridge')"));
      expect(src, contains("escDiag('consume', err)"));
    });

    test('diagnostics are recognised before the shared escape prefix', () {
      final start = src.indexOf('void _onWebViewJsMessage(String raw)');
      expect(start, greaterThan(0));
      final body = src.substring(start, start + 900);
      final diagIdx = body.indexOf('bodock_tbp_escape_diag');
      final escIdx = body.indexOf("raw.contains('bodock_tbp_escape')");
      expect(diagIdx, greaterThan(0));
      expect(escIdx, greaterThan(diagIdx));
      expect(body, contains('_logEscBridgeDiagnostic(raw)'));
    });

    test('Esc is not consumed while an IME composition is active', () {
      expect(src, contains('if (e.isComposing || e.keyCode === 229) return;'));
      // Composition check must run before the Escape branch.
      final composeIdx = src.indexOf('e.isComposing || e.keyCode === 229');
      final branchIdx = src.indexOf("if (e.key === 'Escape' || e.keyCode === 27)");
      expect(composeIdx, greaterThan(0));
      expect(branchIdx, greaterThan(composeIdx));
    });

    test('viewer Dart has no silent catch(_) left and logs close-time teardown errors', () {
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
      expect(src, contains('close-time save skipped'));
      expect(src, contains('platform teardown skipped'));
      expect(src, contains('esc bridge skipped'));
    });
  });

  group('BDK-R50-06 [X19] store view error logging & sanitization', () {
    final src = read('packages/bodock_kernel/lib/src/ui/bodock_store_view.dart');

    test('raw exception text no longer reaches the store UI', () {
      expect(src, contains("'레지스트리를 불러오지 못했습니다: \${BodockErrorSanitizer.sanitize(e)}'"));
      expect(src, contains("'일괄 업데이트 중 오류: \${BodockErrorSanitizer.sanitize(e)}'"));
      expect(src, contains("final safeError = BodockErrorSanitizer.sanitize(e);"));
      expect(src, isNot(contains(r'을 열지 못했습니다: $e')));
      expect(src, isNot(contains(r'제거 실패: $e')));
      expect(src, isNot(contains(r'파일 선택 실패: $e')));
    });

    test('install, updateAll, uninstall, and third-party failures are logged', () {
      for (final tag in <String>[
        'registry refresh failed',
        'updateAll failed',
        'failed: \${BodockErrorSanitizer.sanitize(e)}',
        'local BDM file pick failed',
        'third-party BDM install failed',
      ]) {
        expect(src, contains(tag), reason: 'Missing log tag: $tag');
      }
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });
  });

  group('BDK-R50-08 [X21] BodockSpecialRoomService.loadSettings', () {
    test('empty prefs fall back to the regular classroom defaults', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final settings = await BodockSpecialRoomService.loadSettings();
      expect(settings.type, BodockSpecialRoomType.regularClassroom);
      expect(settings.roomName, isEmpty);
      expect(settings.teacherAbbr, isEmpty);
    });

    test('saved special room prefs are returned intact', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_special_room_type_v1': 2,
        'bodock_special_room_name_v1': '미술실',
        'bodock_special_teacher_abbr_v1': '김',
      });
      final settings = await BodockSpecialRoomService.loadSettings();
      expect(settings.type, BodockSpecialRoomType.fixedTeacherSpecialRoom);
      expect(settings.roomName, '미술실');
      expect(settings.teacherAbbr, '김');
    });

    test('wrongly typed pref value falls back instead of throwing', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_special_room_type_v1': 'not-an-int',
        'bodock_special_room_name_v1': '과학실',
      });
      final settings = await BodockSpecialRoomService.loadSettings();
      expect(settings.type, BodockSpecialRoomType.regularClassroom);
      expect(settings.roomName, isEmpty);
    });

    test('loadSettings catch logs through BodockErrorSanitizer', () {
      final src = read(
        'packages/bodock_kernel/lib/src/services/teacher_parity_service.dart',
      );
      expect(src, contains('Failed to load teacher profile prefs:'));
      expect(src, contains('BodockErrorSanitizer.sanitize(e)'));
      expect(silentCatchRe.hasMatch(src), isFalse);
    });
  });
}
