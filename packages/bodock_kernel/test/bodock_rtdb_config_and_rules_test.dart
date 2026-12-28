import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

File _loadRepoFile(List<String> candidates, String description) {
  for (final path in candidates) {
    final f = File(path);
    if (f.existsSync()) {
      return f;
    }
  }
  fail('$description must exist at repo root (checked: ${candidates.join(', ')})');
}

void main() {
  group('RTDB single base URL constant & database.rules.json parity', () {
    test('kBodockDefaultRtdbBaseUrl is unified across kernel services without changing endpoint', () {
      expect(
        kBodockDefaultRtdbBaseUrl,
        'https://jiwhosboardest-default-rtdb.firebaseio.com',
      );
      expect(
        BodockTimetableAdjustmentService.defaultRtdbBase,
        kBodockDefaultRtdbBaseUrl,
      );
      expect(
        BodockSpecialRoomService.defaultRtdbBase,
        kBodockDefaultRtdbBaseUrl,
      );
      expect(
        BodockMealVoteService.defaultRtdbBase,
        kBodockDefaultRtdbBaseUrl,
      );
    });

    test('database.rules.json parses cleanly and covers all active RTDB paths', () {
      final rulesFile = _loadRepoFile(
        const ['../../database.rules.json', 'database.rules.json'],
        'database.rules.json',
      );

      final parsed = jsonDecode(rulesFile.readAsStringSync()) as Map<String, dynamic>;
      final rules = parsed['rules'] as Map<String, dynamic>;

      expect(rules['.read'], isFalse);
      expect(rules['.write'], isFalse);

      // Core + legacy jiwhosboardest + newly added paths must all be present and non-null
      const expectedTopLevel = <String>[
        'eat_calls',
        'messages',
        'class_tasks',
        'classrooms',
        'demo_active_devices',
        'meal_votes',
        'cloud_pair_sessions',
        'passkey',
        'passkey_pairs',
        'assessments',
        'school_notices',
        'fcm_tokens',
        'meal_calls',
        'message_responses',
        'teacher_inbox',
        'timetable_adjustments',
        'special_rooms',
        'qr_sessions',
        'cloud_notes',
        'bodock_schools',
        'bodock_teachers',
        'bodock_admins',
        'class_sessions',
        'class_session_codes',
      ];
      for (final key in expectedTopLevel) {
        expect(rules.containsKey(key), isTrue, reason: 'Missing RTDB rule node: $key');
      }

      // Verify fcm_tokens rule matches BodockClassroomIdentityService.registerFcmToken payload
      final fcmClassRule =
          ((rules['fcm_tokens'] as Map)['\$school'] as Map)['\$class_key'] as Map;
      expect(fcmClassRule['.read'].toString(), startsWith('auth != null &&'));
      expect(fcmClassRule['.read'].toString(), contains('.bodock.local'));
      expect(fcmClassRule['.write'].toString(), startsWith('auth != null &&'));
      expect(fcmClassRule['.write'].toString(), contains('.bodock.local'));
      expect(fcmClassRule['.validate'].toString(), contains("'token'"));
      expect(fcmClassRule['.validate'].toString(), contains("'platform'"));
      expect(fcmClassRule['.validate'].toString(), contains("'updatedAt'"));

      // BDK-R4-02: eat_calls root requires auth != null while $doc_id stays anonymously readable
      // for legacy EatDock 7081508_1_1 parity. meal_calls and messages remain readable on leaf.
      final eatCallsRule = rules['eat_calls'] as Map;
      expect(eatCallsRule['.read'], 'auth != null');
      expect((eatCallsRule['\$doc_id'] as Map)['.read'], isTrue);
      final eatDocWrite = (eatCallsRule['\$doc_id'] as Map)['.write'].toString();
      expect(
        eatDocWrite,
        startsWith('auth != null &&'),
        reason: 'eat_calls/\$doc_id must require Firebase Auth ID token on write',
      );
      expect(eatDocWrite, contains("newData.hasChildren(['schoolCode', 'grade', 'classNum'])"));

      final mealCallsLatest =
          ((rules['meal_calls'] as Map)['\$school'] as Map)['latest'] as Map;
      expect(mealCallsLatest['.read'], isTrue);
      expect(
        mealCallsLatest['.write'].toString(),
        startsWith('auth != null &&'),
        reason: 'meal_calls/\$school/latest must bind auth != null and classroom email on write',
      );
      expect(mealCallsLatest['.write'].toString(), contains('.bodock.local'));

      final messagesLatest =
          (((rules['messages'] as Map)['\$school'] as Map)['\$class_id']
              as Map)['latest'] as Map;
      expect(messagesLatest['.read'], isTrue);
      expect(
        messagesLatest['.write'].toString(),
        startsWith('auth != null &&'),
        reason: 'messages/\$school/\$class_id/latest must bind auth != null and classroom email on write',
      );
      expect(messagesLatest['.write'].toString(), contains('.bodock.local'));

      // Ensure no invalid RTDB rule helper such as .isMap() leaked into rules
      final rawText = rulesFile.readAsStringSync();
      expect(rawText.contains('.isMap('), isFalse);
    });

    test('database.rules.json defines class_tasks rule matching TaskDock RTDB sync payload', () {
      final rulesFile = _loadRepoFile(
        const ['../../database.rules.json', 'database.rules.json'],
        'database.rules.json',
      );
      final parsed = jsonDecode(rulesFile.readAsStringSync()) as Map<String, dynamic>;
      final rules = parsed['rules'] as Map<String, dynamic>;

      final classTasks = rules['class_tasks'] as Map<String, dynamic>;
      final bySchool = classTasks[r'$school'] as Map<String, dynamic>;
      final byClass = bySchool[r'$class_id'] as Map<String, dynamic>;

      expect(byClass['.read'], isTrue);
      expect(byClass['.write'].toString(), startsWith('auth != null &&'));
      expect(byClass['.write'].toString(), contains('.bodock.local'));

      final validate = byClass['.validate'].toString();
      expect(validate, contains('!newData.exists()'));
      expect(
        validate,
        contains("newData.hasChildren(['schoolCode', 'classId', 'updatedAt'])"),
      );
      expect(validate, contains("newData.child('schoolCode').isString()"));
      expect(validate, contains("newData.child('classId').isString()"));
      expect(validate, contains("newData.child('updatedAt').isNumber()"));
    });

    test('database.rules.json preserves all legacy jiwhosboardest paths and indexes', () {
      final rulesFile = _loadRepoFile(
        const ['../../database.rules.json', 'database.rules.json'],
        'database.rules.json',
      );
      final parsed = jsonDecode(rulesFile.readAsStringSync()) as Map<String, dynamic>;
      final rules = parsed['rules'] as Map<String, dynamic>;

      // eat_calls index & doc validation
      final eatCalls = rules['eat_calls'] as Map<String, dynamic>;
      expect(
        eatCalls['.indexOn'],
        containsAll(<String>['schoolCode', 'cafeteriaNum', 'isOnline', 'lastActive']),
      );
      final eatDoc = eatCalls[r'$doc_id'] as Map<String, dynamic>;
      expect(
        eatDoc['.validate'].toString(),
        contains("newData.child('schoolCode').isString()"),
      );

      // demo_active_devices legacy path (BDK-R4-02: read requires auth)
      final demoDevices = rules['demo_active_devices'] as Map<String, dynamic>;
      expect(demoDevices['.read'], 'auth != null');
      expect((demoDevices[r'$device_id'] as Map)['.write'], 'auth != null');

      // meal_votes legacy path (BDK-R4-02: read requires auth)
      final mealVotes = rules['meal_votes'] as Map<String, dynamic>;
      expect(mealVotes['.read'], 'auth != null');
      expect((mealVotes[r'$vote_key'] as Map)['.write'], 'auth != null');

      // cloud_pair_sessions hardened with auth != null
      final pairSession =
          (rules['cloud_pair_sessions'] as Map)[r'$session_id'] as Map;
      expect(pairSession['.read'].toString(), startsWith('auth != null &&'));
      expect(pairSession['.read'].toString(), contains('.bodock.local'));
      expect(pairSession['.write'].toString(), contains('auth != null'));
      expect(pairSession['.write'].toString(), contains("status"));

      // passkey subtrees (sessions, vaults, auto_otp) & passkey_pairs hardened
      final passkey = rules['passkey'] as Map<String, dynamic>;
      expect(passkey['.read'], isFalse);
      expect(passkey['.write'], isFalse);
      final passkeySession =
          (passkey['sessions'] as Map)[r'$session_id'] as Map;
      expect(passkeySession['.read'].toString(), startsWith('auth != null &&'));
      expect(passkeySession['.read'].toString(), contains("data.child('ownerUid').val() == auth.uid"));
      expect(passkeySession['.read'].toString(), contains("data.child('teacherEmail').val() == auth.token.email"));
      expect(passkeySession['.write'].toString(), startsWith('auth != null &&'));
      expect((passkeySession[r'$other'] as Map)['.validate'], isFalse);
      expect(passkeySession.containsKey('otp'), isFalse);
      expect((passkey['vaults'] as Map).containsKey(r'$teacher_key'), isTrue);
      expect((passkey['auto_otp'] as Map).containsKey(r'$token'), isTrue);
      final passkeyPair =
          (rules['passkey_pairs'] as Map)[r'$pair_id'] as Map;
      expect(passkeyPair['.read'].toString(), startsWith('auth != null &&'));
      expect(passkeyPair['.read'].toString(), contains('.bodock.local'));
      expect(passkeyPair['.write'].toString(), startsWith('auth != null &&'));
      final qrSession =
          (rules['qr_sessions'] as Map)[r'$session_id'] as Map;
      expect(qrSession['.read'], 'auth != null');
      expect(qrSession['.write'].toString(), startsWith('auth != null &&'));

      // assessments & school_notices legacy paths
      final assessments = rules['assessments'] as Map<String, dynamic>;
      expect(assessments['.read'], 'auth != null');
      expect(assessments['.write'].toString(), startsWith('auth != null &&'));
      expect(assessments['.write'].toString(), contains('.bodock.local'));

      final schoolNotices = rules['school_notices'] as Map<String, dynamic>;
      expect(schoolNotices['.read'], isTrue);
      expect(schoolNotices['.write'].toString(), startsWith('auth != null &&'));
      expect(schoolNotices['.write'].toString(), contains('.bodock.local'));

      // meal_calls & messages validation preserved
      final mealCallsLatest =
          ((rules['meal_calls'] as Map)[r'$school'] as Map)['latest'] as Map;
      expect(
        mealCallsLatest['.validate'].toString(),
        contains("newData.hasChildren(['schoolCode', 'called'])"),
      );
      final messagesLatest =
          (((rules['messages'] as Map)[r'$school'] as Map)[r'$class_id'] as Map)['latest']
              as Map;
      expect(
        messagesLatest['.validate'].toString(),
        contains("newData.hasChildren(['schoolCode', 'classId', 'text', 'sentAt'])"),
      );
    });

    test('docs/EXTERNAL_API.md references canonical RTDB URL and core schema paths', () {
      final docFile = _loadRepoFile(
        const ['../../docs/EXTERNAL_API.md', 'docs/EXTERNAL_API.md'],
        'docs/EXTERNAL_API.md',
      );

      final content = docFile.readAsStringSync();
      expect(content, contains(kBodockDefaultRtdbBaseUrl));
      expect(
        content.contains('bodock-4e0af-default-rtdb.firebaseio.com'),
        isFalse,
        reason: 'docs/EXTERNAL_API.md must not reference deprecated 404 RTDB host',
      );
      expect(content, contains('eat_calls/{schoolCode}_{grade}_{classNum}.json'));
      expect(content, contains('meal_calls/{schoolCode}/latest.json'));
      expect(content, contains('messages/{schoolCode}/{targetClass}/latest.json'));
      expect(content, contains('class_tasks/{schoolCode}/{classId}.json'));
    });

    test('Track S-3: class_session_codes, class_sessions, message_responses, class_tasks, messages, eat_calls hardened', () {
      final repoRoot = Directory.current.path.endsWith('bodock_kernel')
          ? Directory.current.parent.parent
          : Directory.current;
      final rulesFile = File('${repoRoot.path}/database.rules.json');
      final rules = (jsonDecode(rulesFile.readAsStringSync()) as Map<String, dynamic>)['rules']
          as Map<String, dynamic>;

      // 1. class_session_codes: no root .read (anti-enumeration), 6-digit regex, ownership guard, $other: false
      final codesNode = rules['class_session_codes'] as Map<String, dynamic>;
      expect(codesNode.containsKey('.read'), isFalse);
      final joinCodeRule = codesNode[r'$join_code'] as Map<String, dynamic>;
      expect(joinCodeRule['.read'], isTrue);
      expect(joinCodeRule['.write'].toString(), contains('auth != null'));
      expect(joinCodeRule['.write'].toString(), contains('teacherUid'));
      expect(joinCodeRule['.validate'].toString(), contains(r'/^[0-9]{6,8}$/'));
      expect(joinCodeRule['.write'].toString(), contains("!data.exists() && newData.child('teacherUid').val() == auth.uid"));
      expect(joinCodeRule['.validate'].toString(), contains("'active'"));
      expect(joinCodeRule['.validate'].toString(), contains("'ended'"));
      expect((joinCodeRule[r'$other'] as Map<String, dynamic>)['.validate'], isFalse);

      // 2. class_sessions: teacher ownership guard, post-end student write block, $other: false
      final sessClass = ((rules['class_sessions'] as Map)[r'$school'] as Map)[r'$class_id']
          as Map<String, dynamic>;
      // G5: scoped .read on $class_id, participants, and responses (teacherUid / same school / legacy fallback)
      final classRead = sessClass['.read'].toString();
      expect(classRead, contains('auth != null'));
      expect(classRead, contains("meta/teacherUid').val() == auth.uid"));
      expect(classRead, contains(r"$school.toLowerCase() + '.bodock.local'"));
      expect(classRead, contains("!data.child('meta/teacherUid').exists()"));
      expect(sessClass['.write'].toString(), contains('teacherUid'));
      final metaRule = sessClass['meta'] as Map<String, dynamic>;
      expect(metaRule['.read'], isTrue);
      expect(metaRule['.write'].toString(), contains('teacherUid'));
      expect(metaRule['.validate'].toString(), contains(r'/^[0-9]{6,8}$/'));
      expect((metaRule[r'$other'] as Map<String, dynamic>)['.validate'], isFalse);
      final qRule = sessClass['active_question'] as Map<String, dynamic>;
      expect(qRule['.read'], isTrue);
      expect(qRule['.write'].toString(), contains('teacherUid'));
      expect((qRule[r'$other'] as Map<String, dynamic>)['.validate'], isFalse);
      final partRule = sessClass['participants'] as Map<String, dynamic>;
      final partRead = partRule['.read'].toString();
      expect(partRead, contains("meta/teacherUid').val() == auth.uid"));
      expect(partRead, contains(r"$school.toLowerCase() + '.bodock.local'"));
      expect(partRead, contains("!data.parent().child('meta/teacherUid').exists()"));
      final partItem = partRule[r'$participant_id'] as Map<String, dynamic>;
      expect(partItem['.write'].toString(), contains("meta/status').val() == 'active'"));
      expect(partItem['.write'].toString(), contains("meta/expiresAt').isNumber()"));
      expect(partItem['.write'].toString(), contains("now < data.parent().parent().child('meta/expiresAt').val()"));
      expect(partItem['.write'].toString(), contains("meta/teacherUid').val() == auth.uid"));
      expect(partItem['.write'].toString(), contains("!data.exists()"));
      expect(partItem['.write'].toString(), contains("newData.child('joinedAt').val() == data.child('joinedAt').val()"));
      expect((partItem[r'$other'] as Map<String, dynamic>)['.validate'], isFalse);
      final respRule = sessClass['responses'] as Map<String, dynamic>;
      final respRead = respRule['.read'].toString();
      expect(respRead, contains("meta/teacherUid').val() == auth.uid"));
      expect(respRead, contains(r"$school.toLowerCase() + '.bodock.local'"));
      expect(respRead, contains("!data.parent().child('meta/teacherUid').exists()"));
      final respItem = respRule[r'$participant_id'] as Map<String, dynamic>;
      expect(respItem['.write'].toString(), contains("meta/status').val() == 'active'"));
      expect(respItem['.write'].toString(), contains("meta/expiresAt').isNumber()"));
      expect(respItem['.write'].toString(), contains("now < data.parent().parent().child('meta/expiresAt').val()"));
      expect(respItem['.write'].toString(), contains("meta/teacherUid').val() == auth.uid"));
      expect(respItem['.write'].toString(), contains("!data.exists()"));
      expect(respItem['.write'].toString(), contains("newData.child('promptId').val() != data.child('promptId').val()"));
      expect((respItem['nickname'] as Map<String, dynamic>)['.validate'].toString(), contains('>= 1'));
      expect((respItem[r'$other'] as Map<String, dynamic>)['.validate'], isFalse);

      // 3. message_responses & byClass: anti-enumeration + read/write + all 6 client keys + $other: false
      expect((rules['messages'] as Map).containsKey('.read'), isFalse);
      expect((rules['messages'] as Map).containsKey('.write'), isFalse);
      expect((rules['message_responses'] as Map).containsKey('.read'), isFalse);
      expect((rules['message_responses'] as Map).containsKey('.write'), isFalse);
      final msgResp = (rules['message_responses'] as Map)[r'$resp_key'] as Map<String, dynamic>;
      expect(msgResp['.read'], 'auth != null');
      expect(msgResp['.write'], 'auth != null');
      expect(msgResp['.validate'].toString(), contains("newData.hasChildren(['respondedAt'])"));
      expect((msgResp['response'] as Map)['.validate'].toString(), contains('<= 64'));
      expect((msgResp['responseText'] as Map)['.validate'].toString(), contains('<= 500'));
      expect((msgResp['respondedAt'] as Map)['.validate'].toString(), contains('isNumber()'));
      expect((msgResp['classLabel'] as Map)['.validate'].toString(), contains('<= 32'));
      expect((msgResp['schoolCode'] as Map)['.validate'].toString(), contains('<= 48'));
      expect((msgResp['responderName'] as Map)['.validate'].toString(), contains('<= 64'));
      expect((msgResp[r'$other'] as Map)['.validate'], isFalse);
      final byClass = (msgResp['byClass'] as Map)[r'$class_key'] as Map<String, dynamic>;
      expect(byClass['.read'], 'auth != null');
      expect(byClass['.write'], 'auth != null');
      expect(byClass['.validate'].toString(), contains("newData.hasChildren(['respondedAt', 'classLabel'])"));
      expect((byClass['response'] as Map)['.validate'].toString(), contains('<= 64'));
      expect((byClass['responseText'] as Map)['.validate'].toString(), contains('<= 500'));
      expect((byClass['respondedAt'] as Map)['.validate'].toString(), contains('isNumber()'));
      expect((byClass['classLabel'] as Map)['.validate'].toString(), contains('<= 32'));
      expect((byClass['schoolCode'] as Map)['.validate'].toString(), contains('<= 48'));
      expect((byClass['responderName'] as Map)['.validate'].toString(), contains('<= 64'));
      expect((byClass[r'$other'] as Map)['.validate'], isFalse);

      // 4. class_tasks: $other: false + field length caps
      final tasksNode = ((rules['class_tasks'] as Map)[r'$school'] as Map)[r'$class_id']
          as Map<String, dynamic>;
      expect((tasksNode['updatedBy'] as Map)['.validate'].toString(), contains('<= 64'));
      expect((tasksNode[r'$other'] as Map)['.validate'], isFalse);

      // 5. messages: schoolCode == $school binding + length caps
      final msgLatest = (((rules['messages'] as Map)[r'$school'] as Map)[r'$class_id'] as Map)['latest']
          as Map<String, dynamic>;
      expect(msgLatest['.validate'].toString(), contains(r'== $school'));
      expect((msgLatest['title'] as Map)['.validate'].toString(), contains('<= 200'));
      expect((msgLatest['body'] as Map)['.validate'].toString(), contains('<= 1000'));

      // 6. eat_calls: length caps preserved alongside auth != null
      final eatDoc = (rules['eat_calls'] as Map)[r'$doc_id'] as Map<String, dynamic>;
      expect(eatDoc['.write'].toString(), startsWith('auth != null &&'));
      expect((eatDoc['mealMessage'] as Map)['.validate'].toString(), contains('<= 500'));

      // 7. RTDB_RULES_DEPLOYMENT.md documents Track O/Q paths
      final docText = File('${repoRoot.path}/docs/RTDB_RULES_DEPLOYMENT.md').readAsStringSync();
      expect(docText, contains('class_sessions'));
      expect(docText, contains('class_session_codes'));
      expect(docText, contains('byClass'));
    });

    test('BDK-R4-01: school-scoped RTDB nodes bind .bodock.local classroom email and preserve 7081508_1_1 parity', () {
      final rulesFile = _loadRepoFile(
        const ['../../database.rules.json', 'database.rules.json'],
        'database.rules.json',
      );
      final rules = (jsonDecode(rulesFile.readAsStringSync()) as Map<String, dynamic>)['rules']
          as Map<String, dynamic>;

      final eatWrite = ((rules['eat_calls'] as Map)[r'$doc_id'] as Map)['.write'].toString();
      expect(eatWrite, contains(r"$doc_id.beginsWith(newData.child('schoolCode').val() + '_')"));
      expect(eatWrite, contains(".endsWith('@' + newData.child('schoolCode').val().toLowerCase() + '.bodock.local')"));
      expect(eatWrite, contains("auth.token.email == null || !auth.token.email.toLowerCase().endsWith('.bodock.local')"));

      // EatDock 7081508_1_1 doc stays anonymously readable while root enumeration requires auth (BDK-R4-02)
      expect((rules['eat_calls'] as Map)['.read'], 'auth != null');
      expect(((rules['eat_calls'] as Map)[r'$doc_id'] as Map)['.read'], isTrue);

      final schoolScopedWrites = <String>[
        ((rules['messages'] as Map)[r'$school'] as Map)[r'$class_id']['latest']['.write'].toString(),
        ((rules['meal_calls'] as Map)[r'$school'] as Map)['latest']['.write'].toString(),
        ((rules['classrooms'] as Map)[r'$school'] as Map)['.write'].toString(),
        ((rules['class_tasks'] as Map)[r'$school'] as Map)[r'$class_id']['.write'].toString(),
        ((rules['teacher_inbox'] as Map)[r'$school'] as Map)[r'$target_key']['.write'].toString(),
        ((rules['timetable_adjustments'] as Map)[r'$school'] as Map)[r'$class_key']['.write'].toString(),
        ((rules['special_rooms'] as Map)[r'$school'] as Map)[r'$room_id']['reservations']['.write'].toString(),
        ((rules['fcm_tokens'] as Map)[r'$school'] as Map)[r'$class_key']['.read'].toString(),
        ((rules['fcm_tokens'] as Map)[r'$school'] as Map)[r'$class_key']['.write'].toString(),
      ];
      for (final expr in schoolScopedWrites) {
        expect(expr, startsWith('auth != null &&'));
        expect(expr, contains(r"$school.toLowerCase() + '.bodock.local'"));
      }

      // Global nodes reject classroom hidden accounts
      expect((rules['school_notices'] as Map)['.write'].toString(), contains("!auth.token.email.toLowerCase().endsWith('.bodock.local')"));
      expect((rules['assessments'] as Map)['.write'].toString(), contains("!auth.token.email.toLowerCase().endsWith('.bodock.local')"));
    });

    test('BDK-R4-02: RTDB anonymous .read: true is narrowed without breaking EatDock 7081508_1_1', () {
      final rulesFile = _loadRepoFile(
        const ['../../database.rules.json', 'database.rules.json'],
        'database.rules.json',
      );
      final rules = (jsonDecode(rulesFile.readAsStringSync()) as Map<String, dynamic>)['rules']
          as Map<String, dynamic>;

      // Root enumeration blocked; per-classroom EatDock read preserved
      expect((rules['eat_calls'] as Map)['.read'], 'auth != null');
      expect(((rules['eat_calls'] as Map)[r'$doc_id'] as Map)['.read'], isTrue);

      // Sensitive/enumerable nodes require auth != null
      expect((rules['demo_active_devices'] as Map)['.read'], 'auth != null');
      expect((rules['meal_votes'] as Map)['.read'], 'auth != null');
      expect(((rules['message_responses'] as Map)[r'$resp_key'] as Map)['.read'], 'auth != null');
      expect(
        ((((rules['message_responses'] as Map)[r'$resp_key'] as Map)['byClass']
            as Map)[r'$class_key'] as Map)['.read'],
        'auth != null',
      );
      expect(((rules['cloud_notes'] as Map)[r'$room_key'] as Map)['.read'], 'auth != null');

      // School-scoped sensitive nodes require auth AND bind .bodock.local to $school
      for (final readExpr in <String>[
        ((rules['teacher_inbox'] as Map)[r'$school'] as Map)[r'$target_key']['.read'].toString(),
        ((rules['classrooms'] as Map)[r'$school'] as Map)['.read'].toString(),
      ]) {
        expect(readExpr, startsWith('auth != null &&'));
        expect(readExpr, contains(r"$school.toLowerCase() + '.bodock.local'"));
      }

      // Intentionally preserved public/legacy reads
      expect(
        (((rules['messages'] as Map)[r'$school'] as Map)[r'$class_id'] as Map)['latest']['.read'],
        isTrue,
      );
      expect(((rules['meal_calls'] as Map)[r'$school'] as Map)['latest']['.read'], isTrue);
      expect(
        ((rules['class_tasks'] as Map)[r'$school'] as Map)[r'$class_id']['.read'],
        isTrue,
      );
      expect((rules['school_notices'] as Map)['.read'], isTrue);
      expect((rules['bodock_schools'] as Map)['.read'], isTrue);
    });

    test('buildBodockRtdbUrl / buildBodockRtdbUri attaches ?auth=<idToken> only when non-empty', () {
      expect(
        buildBodockRtdbUrl(kBodockDefaultRtdbBaseUrl, 'eat_calls/7081508_1_1'),
        'https://jiwhosboardest-default-rtdb.firebaseio.com/eat_calls/7081508_1_1.json',
      );
      expect(
        buildBodockRtdbUrl(
          kBodockDefaultRtdbBaseUrl,
          '/eat_calls/7081508_1_1.json',
          idToken: '  ',
        ),
        'https://jiwhosboardest-default-rtdb.firebaseio.com/eat_calls/7081508_1_1.json',
      );
      final authed = buildBodockRtdbUri(
        kBodockDefaultRtdbBaseUrl,
        'messages/7081508/1-1/latest',
        idToken: 'eyJ_test+tok/123=',
      );
      expect(authed.path, '/messages/7081508/1-1/latest.json');
      expect(authed.queryParameters['auth'], 'eyJ_test+tok/123=');
    });
  });
}
