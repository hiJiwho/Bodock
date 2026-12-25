import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/database.rules.json').existsSync() &&
        File('${dir.path}/firestore.rules').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final root = _findRepoRoot();

  group('BDK-R26-01 & BDK-R26-02: database.rules.json hardening', () {
    late Map<String, dynamic> rules;

    setUpAll(() {
      final decoded = jsonDecode(
        File('${root.path}/database.rules.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      rules = decoded['rules'] as Map<String, dynamic>;
    });

    test('passkey/sessions guards accessToken, refreshToken, and token writes with teacherEmail match', () {
      final writeRule =
          ((((rules['passkey'] as Map)['sessions'] as Map)[r'$session_id'] as Map)['.write'])
              .toString();
      expect(writeRule, contains("!newData.hasChild('accessToken')"));
      expect(writeRule, contains("!newData.hasChild('refreshToken')"));
      expect(writeRule, contains("!newData.hasChild('token')"));
      expect(writeRule, contains("newData.child('teacherEmail').val() == auth.token.email"));
    });

    test('class_tasks validates schoolCode matches \$school path segment', () {
      final validateRule =
          (((rules['class_tasks'] as Map)[r'$school'] as Map)[r'$class_id'] as Map)['.validate']
              .toString();
      expect(validateRule, contains(r"newData.child('schoolCode').val() == $school"));
    });
  });

  group('BDK-R26-03: firestore.rules document squatting hardening', () {
    test('teachers_cloud and cloud_connections restrict create to isOwner(uid) || isAdmin()', () {
      final fsRules = File('${root.path}/firestore.rules').readAsStringSync();
      for (final blockHeader in const [
        'match /teachers_cloud/{uid} {',
        'match /cloud_connections/{uid} {',
      ]) {
        final start = fsRules.indexOf(blockHeader);
        expect(start, isNot(-1), reason: 'Missing $blockHeader');
        final end = fsRules.indexOf('\n    }', start + blockHeader.length);
        final block = fsRules.substring(start, end + 6);
        expect(
          block,
          contains('allow create: if isAdmin() || (isOwner(uid) && !isClassroomEmail() && noPrivilegedFields(request.resource.data));'),
        );
      }
    });
  });

  group('BDK-R26-04 & BDK-R26-05: Functions hardening contracts', () {
    test('bdm_cloud.js lowercases origins and neutralizes XML/ECMAScript MIMEs', () {
      final src = File('${root.path}/functions/src/bdm_cloud.js').readAsStringSync();
      expect(src, contains('origin.trim().toLowerCase()'));
      expect(src, contains("'application/xml'"));
      expect(src, contains("'text/xml'"));
      expect(src, contains("'application/ecmascript'"));
    });

    test('comcigan.js caps query length and guards empty regionShort in by-neis', () {
      final src = File('${root.path}/functions/src/comcigan.js').readAsStringSync();
      expect(src, contains('const MAX_QUERY_LEN = 128;'));
      expect(src, contains('.slice(0, MAX_QUERY_LEN)'));
      expect(
        src,
        contains("const matched = regionShort\n            ? candidates.filter((c) => String(c?.region || '').includes(regionShort))\n            : candidates;"),
      );
    });
  });
}
