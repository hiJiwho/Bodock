import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/firestore.rules').existsSync() &&
        File('${dir.path}/hosting/bodock-admin/index.html').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate Bodock repo root from ${Directory.current.path}');
}

String _extractMatchBlock(String rules, String header) {
  final start = rules.indexOf(header);
  expect(start, isNonNegative, reason: 'Missing Firestore rule block: $header');
  final openBrace = rules.indexOf('{', start + header.length);
  expect(openBrace, isNonNegative);
  var depth = 0;
  for (var i = openBrace; i < rules.length; i++) {
    final ch = rules[i];
    if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0) {
        return rules.substring(start, i + 1);
      }
    }
  }
  fail('Unclosed Firestore rule block for $header');
}

void main() {
  late Directory root;

  setUpAll(() {
    root = _findRepoRoot();
  });

  group('firestore.rules owner/admin hardening', () {
    late String rules;

    setUpAll(() {
      rules = File('${root.path}/firestore.rules').readAsStringSync();
    });

    test('defines crash-safe isResourceOwner and classroom email helpers', () {
      expect(rules, contains('function isResourceOwner(data)'));
      expect(rules, contains("data.get('uid', '') == request.auth.uid"));
      expect(rules, contains("data.get('ownerUid', '') == request.auth.uid"));
      expect(rules, contains("data.get('email', '') == request.auth.token.email"));
      expect(rules, contains('function isClassroomEmail()'));
      expect(rules, contains('function classroomMatchesSchool(schoolId)'));
      expect(rules, contains(r"\\.bodock\\.local$"));
    });

    test('teacher_profiles restricts read and write to owner or admin (BDK-R4-01)', () {
      final block = _extractMatchBlock(rules, 'match /teacher_profiles/{uid}');
      expect(block, contains('allow read: if isOwner(uid) || isAdmin();'));
      expect(block, contains('allow create: if isAdmin() || (isOwner(uid) && !isClassroomEmail() && noPrivilegedFields(request.resource.data));'));
      expect(block, contains('allow update: if isAdmin() || (isOwner(uid) && !isClassroomEmail() && privilegedFieldsUnchanged());'));
      expect(block, contains('allow delete: if isAdmin() || (isOwner(uid) && !isClassroomEmail());'));
      expect(block, isNot(contains('allow read: if signedIn();')));
    });

    test('schools subcollections restrict write to admin (BDK-R4-01)', () {
      final rootBlock = _extractMatchBlock(rules, 'match /schools/{schoolId}');
      expect(rootBlock, contains('allow write: if isAdmin();'));
      final subBlock = _extractMatchBlock(rules, 'match /schools/{schoolId}/{document=**}');
      expect(subBlock, contains('allow write: if isAdmin();'));
      expect(subBlock, isNot(contains('allow write: if signedIn();')));
    });

    test('homeroom_notices, devices, classrooms, and eat_calls remove bare signedIn() access (BDK-R4-01)', () {
      final notices = _extractMatchBlock(rules, 'match /homeroom_notices/{id}');
      expect(notices, isNot(contains('allow write: if signedIn();')));
      expect(notices, contains('isResourceOwner(request.resource.data)'));

      final devices = _extractMatchBlock(rules, 'match /devices/{document=**}');
      expect(devices, isNot(contains('allow read, write: if signedIn();')));
      expect(devices, contains('isResourceOwner(resource.data)'));

      for (final header in const ['match /classrooms/{id}', 'match /eat_calls/{id}']) {
        final block = _extractMatchBlock(rules, header);
        expect(block, isNot(contains('allow read, write: if signedIn();')));
        expect(block, contains("classroomMatchesSchool(resource.data.get('schoolCode', ''))"));
        expect(block, contains("classroomMatchesSchool(request.resource.data.get('schoolCode', ''))"));
      }
    });

    test('admins collection blocks non-admin list enumeration', () {
      final block = _extractMatchBlock(rules, 'match /admins/{uid}');
      expect(block, contains('allow get: if isOwner(uid) || isAdmin();'));
      expect(block, contains('allow list: if isAdmin();'));
      expect(block, contains('allow write: if false;'));
      expect(rules, isNot(contains('match /admins/{document=**}')));
    });

    test('registrationKeys removes public allow get and restricts read/write to admin (BDK-R3-06)', () {
      final block = _extractMatchBlock(rules, 'match /registrationKeys/{key}');
      expect(block, isNot(contains('allow get: if true;')));
      expect(block, contains('allow get, list: if isAdmin();'));
      expect(block, contains('allow create, update, delete: if isAdmin();'));
    });

    test('personalAuthKeys removes public allow get and enforces path uid match on create/update (BDK-R3-06)', () {
      final block = _extractMatchBlock(rules, 'match /personalAuthKeys/{tokenId}');
      expect(block, isNot(contains('allow get: if true;')));
      expect(block, isNot(contains('allow create, update, delete: if signedIn();')));
      expect(block, contains('allow get: if isAdmin() || isOwner(tokenId) || (resource != null && isResourceOwner(resource.data));'));
      expect(block, contains('allow create: if isAdmin() || (isOwner(tokenId) && !isClassroomEmail() && isResourceOwner(request.resource.data));'));
      expect(block, contains('allow update: if isAdmin() || (isOwner(tokenId) && !isClassroomEmail() && isResourceOwner(resource.data) && isResourceOwner(request.resource.data) && ownerFieldsUnchanged());'));
      expect(block, contains('allow delete: if isAdmin() || (!isClassroomEmail() && (isOwner(tokenId) || isResourceOwner(resource.data)));'));
    });

    test('teachers_cloud and cloud_connections scope access to owner or admin', () {
      final teachersBlock = _extractMatchBlock(rules, 'match /teachers_cloud/{uid}');
      expect(teachersBlock, contains('isOwner(uid) || isAdmin()'));
      expect(teachersBlock, isNot(contains('allow read, write: if signedIn();')));

      final teachersSub = _extractMatchBlock(rules, 'match /teachers_cloud/{uid}/{document=**}');
      expect(teachersSub, contains('allow read: if isOwner(uid) || isAdmin();'));
      expect(teachersSub, contains('allow write: if isAdmin() || (isOwner(uid) && !isClassroomEmail());'));

      final connBlock = _extractMatchBlock(rules, 'match /cloud_connections/{uid}');
      expect(connBlock, contains('isOwner(uid) || isAdmin()'));
      expect(connBlock, isNot(contains('allow read, write: if signedIn();')));

      final connSub = _extractMatchBlock(rules, 'match /cloud_connections/{uid}/{document=**}');
      expect(connSub, contains('allow read: if isOwner(uid) || isAdmin();'));
      expect(connSub, contains('allow write: if isAdmin() || (isOwner(uid) && !isClassroomEmail());'));
    });

    test('token_requests, cloud_pair_sessions, and teacher_lesson_states require owner or admin', () {
      for (final header in const [
        'match /token_requests/{id}',
        'match /cloud_pair_sessions/{id}',
        'match /teacher_lesson_states/{id}',
      ]) {
        final block = _extractMatchBlock(rules, header);
        expect(block, isNot(contains('allow read, write: if signedIn();')));
        expect(block, contains('isResourceOwner(request.resource.data)'));
        expect(block, contains('isResourceOwner(resource.data)'));
      }
    });

    test('retains default deny-all fallback', () {
      final fallback = _extractMatchBlock(rules, 'match /{document=**}');
      expect(fallback, contains('allow read, write: if false;'));
    });
  });

  group('hosting/bodock-admin auth token & RTDB key hardening', () {
    late String html;

    setUpAll(() {
      html = File('${root.path}/hosting/bodock-admin/index.html').readAsStringSync();
    });

    test('does not monkey-patch global window.fetch or rely on loose prefix match', () {
      expect(html, isNot(contains('window.fetch =')));
      expect(html, isNot(contains("url.startsWith('https://bodock-default-rtdb')")));
      expect(html, isNot(contains('let ADMIN_TOKEN')));
    });

    test('uses strict-origin rtdbFetch with fresh Firebase ID token and 401 refresh retry', () {
      expect(html, contains('const RTDB_ORIGIN = new URL(RTDB_BASE).origin;'));
      expect(html, contains('parsed.origin !== RTDB_ORIGIN'));
      expect(html, contains('user.getIdToken(forceRefresh)'));
      expect(html, contains('res.status === 401'));
      expect(html, contains('getAdminIdToken(true)'));
    });

    test('validates schoolId format before PUT and RTDB key safety before DELETE', () {
      expect(html, contains('SCHOOL_ID_PATTERN'));
      expect(html, contains('if (!isValidSchoolId(schoolId))'));
      expect(html, contains('if (!isSafeRtdbKey(id))'));
    });

    test('awaits signOut for non-admin users and avoids innerHTML', () {
      expect(html, contains('await firebase.auth().signOut()'));
      expect(html, isNot(contains('.innerHTML')));
    });
  });
}
