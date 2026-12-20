import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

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
      final candidates = <String>[
        '../../database.rules.json',
        'database.rules.json',
      ];
      File? rulesFile;
      for (final path in candidates) {
        final f = File(path);
        if (f.existsSync()) {
          rulesFile = f;
          break;
        }
      }
      expect(rulesFile, isNotNull, reason: 'database.rules.json must exist at repo root');

      final parsed = jsonDecode(rulesFile!.readAsStringSync()) as Map<String, dynamic>;
      final rules = parsed['rules'] as Map<String, dynamic>;

      expect(rules['.read'], isFalse);
      expect(rules['.write'], isFalse);

      // Core + newly added paths must all be present and non-null
      const expectedTopLevel = <String>[
        'eat_calls',
        'messages',
        'class_tasks',
        'classrooms',
        'meal_votes',
        'passkey',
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
      ];
      for (final key in expectedTopLevel) {
        expect(rules.containsKey(key), isTrue, reason: 'Missing RTDB rule node: $key');
      }

      // Verify fcm_tokens rule matches BodockClassroomIdentityService.registerFcmToken payload
      final fcmClassRule =
          ((rules['fcm_tokens'] as Map)['\$school'] as Map)['\$class_key'] as Map;
      expect(fcmClassRule['.read'], 'auth != null');
      expect(fcmClassRule['.write'], 'auth != null');
      expect(fcmClassRule['.validate'].toString(), contains("'token'"));
      expect(fcmClassRule['.validate'].toString(), contains("'platform'"));
      expect(fcmClassRule['.validate'].toString(), contains("'updatedAt'"));


      // 9-2: eat_calls, meal_calls, and messages must reject unauthenticated writes
      // while preserving anonymous classroom reads (.read: true).
      final eatCallsRule = rules['eat_calls'] as Map;
      expect(eatCallsRule['.read'], isTrue);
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
        mealCallsLatest['.write'],
        'auth != null',
        reason: 'meal_calls/\$school/latest must require auth != null on write',
      );

      final messagesLatest =
          (((rules['messages'] as Map)['\$school'] as Map)['\$class_id']
              as Map)['latest'] as Map;
      expect(messagesLatest['.read'], isTrue);
      expect(
        messagesLatest['.write'],
        'auth != null',
        reason: 'messages/\$school/\$class_id/latest must require auth != null on write',
      );

      // Ensure no invalid RTDB rule helper such as .isMap() leaked into rules
      final rawText = rulesFile.readAsStringSync();
      expect(rawText.contains('.isMap('), isFalse);
    });

    test('docs/EXTERNAL_API.md references canonical RTDB URL and core schema paths', () {
      final candidates = <String>[
        '../../docs/EXTERNAL_API.md',
        'docs/EXTERNAL_API.md',
      ];
      File? docFile;
      for (final path in candidates) {
        final f = File(path);
        if (f.existsSync()) {
          docFile = f;
          break;
        }
      }
      expect(docFile, isNotNull, reason: 'docs/EXTERNAL_API.md must exist at repo root');

      final content = docFile!.readAsStringSync();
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
