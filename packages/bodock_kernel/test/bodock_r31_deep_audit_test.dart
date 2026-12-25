import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _repoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/database.rules.json').existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  return Directory.current.path;
}

void main() {
  group('BDK-R31-07: BodockErrorSanitizer extended redaction', () {
    test('redacts standalone JWT, Google API key, OAuth tokens, URL-encoded & Map secrets', () {
      const sample = 'err jwt=eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcDEF12345678 '
          'key=AIzaSyDummyKeyForUnitTest123456789012345 '
          'acc=ya29.a0AfH6SMB_dummy_access_token_value '
          'ref=1//0gDummyRefreshTokenValue123456789 '
          'url=https://example.com/?refresh_token%3DSECRET_ENC%26ok=1&refreshToken=SECRET_CAMEL '
          'map={idToken: SECRET_MAP_VAL, ok: true}';
      final sanitized = BodockErrorSanitizer.sanitize(sample);
      expect(sanitized, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      expect(sanitized, isNot(contains('AIzaSyDummyKeyForUnitTest123456789012345')));
      expect(sanitized, isNot(contains('ya29.a0AfH6SMB_dummy_access_token_value')));
      expect(sanitized, isNot(contains('1//0gDummyRefreshTokenValue123456789')));
      expect(sanitized, isNot(contains('SECRET_ENC')));
      expect(sanitized, isNot(contains('SECRET_CAMEL')));
      expect(sanitized, isNot(contains('SECRET_MAP_VAL')));
      expect(sanitized, contains('ok=1'));
    });
  });

  group('BDK-R31-07b: BodockBdmPackageReader Windows reserved names', () {
    test('rejects CON, NUL.json, and nested COM1.js entry paths', () {
      for (final bad in const ['CON', 'NUL.json', 'assets/COM1.js', 'sub/LPT9/a.txt']) {
        expect(
          () => BodockBdmPackageReader.validateEntryPath(bad),
          throwsA(
            isA<BodockBdmPackageException>().having(
              (e) => e.code,
              'code',
              BodockBdmPackageErrorCodes.unsafeEntryPath,
            ),
          ),
        );
      }
      expect(() => BodockBdmPackageReader.validateEntryPath('assets/console.js'), returnsNormally);
    });
  });

  group('BDK-R31-07c: BoardestLegacyMigrationLoader stale secret cleanup', () {
    test('purges stale auth_refresh_token even when target exists and purges sensitive bst_* keys', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_cloud_refresh_token_v1': 'existing-token',
        'auth_refresh_token': 'stale-legacy-refresh',
        'bst_refresh_token': 'stale-bst-refresh',
        'bst_safe_flag': 'keep-me',
      });
      await BoardestLegacyMigrationLoader.runOnce(force: true);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('auth_refresh_token'), isFalse);
      expect(prefs.containsKey('bst_refresh_token'), isFalse);
      expect(prefs.getString('bodock_migrated_bst_safe_flag'), equals('keep-me'));
    });
  });

  group('BDK-R31-05: Firebase RTDB & Firestore Round 31 rules parity', () {
    test('database.rules.json enforces ownerUid delete guard & passkey/session hardening', () {
      final root = _repoRoot();
      final rulesJson = jsonDecode(
        File('$root/database.rules.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final rules = rulesJson['rules'] as Map<String, dynamic>;

      final cpsWrite = (rules['cloud_pair_sessions'] as Map)['\$session_id']['.write'] as String;
      expect(cpsWrite, contains("(!newData.exists() && (!data.hasChild('ownerUid') || data.child('ownerUid').val() == auth.uid))"));

      final ppWrite = (rules['passkey_pairs'] as Map)['\$pair_id']['.write'] as String;
      expect(ppWrite, contains("(!newData.exists() && (!data.hasChild('ownerUid') || data.child('ownerUid').val() == auth.uid))"));

      final pkRead = (rules['passkey'] as Map)['sessions']['\$session_id']['.read'] as String;
      expect(pkRead, contains("!auth.token.email.toLowerCase().endsWith('.bodock.local')"));

      final aqWrite = (rules['class_sessions'] as Map)['\$school']['\$class_id']['active_question']['.write'] as String;
      expect(aqWrite, contains("data.parent().child('meta/teacherUid').val() == auth.uid"));
      expect(aqWrite, isNot(contains("!data.parent().child('meta/teacherUid').exists()")));
    });

    test('firestore.rules enforces ownerFieldsUnchanged & lowercase classroomMatchesSchool', () {
      final root = _repoRoot();
      final fsRules = File('$root/firestore.rules').readAsStringSync();
      expect(fsRules, contains("request.auth.token.email.lower().endsWith('@' + schoolId.lower() + '.bodock.local')"));
      expect(fsRules, contains('function ownerFieldsUnchanged()'));
      expect(fsRules, contains('ownerFieldsUnchanged()'));
      expect(fsRules, contains("(!('createdAt' in request.resource.data) || request.resource.data.createdAt == request.time)"));
    });
  });
}
