import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Simple in-memory Firebase RTDB REST simulator for deterministic O-1 tests.
class _FakeRtdb {
  final Map<String, dynamic> root = <String, dynamic>{};

  dynamic _readPath(List<String> segments) {
    dynamic cur = root;
    for (final seg in segments) {
      if (cur is Map && cur.containsKey(seg)) {
        cur = cur[seg];
      } else {
        return null;
      }
    }
    return cur;
  }

  void _writePath(List<String> segments, dynamic value, {bool merge = false}) {
    if (segments.isEmpty) return;
    Map<String, dynamic> cur = root;
    for (var i = 0; i < segments.length - 1; i++) {
      final seg = segments[i];
      if (cur[seg] is! Map<String, dynamic>) {
        cur[seg] = <String, dynamic>{};
      }
      cur = cur[seg] as Map<String, dynamic>;
    }
    final last = segments.last;
    if (merge && cur[last] is Map<String, dynamic> && value is Map) {
      (cur[last] as Map<String, dynamic>).addAll(
        Map<String, dynamic>.from(value),
      );
    } else {
      cur[last] = value;
    }
  }

  void _deletePath(List<String> segments) {
    if (segments.isEmpty) return;
    dynamic cur = root;
    for (var i = 0; i < segments.length - 1; i++) {
      if (cur is! Map) return;
      cur = cur[segments[i]];
    }
    if (cur is Map) {
      cur.remove(segments.last);
    }
  }

  MockClient buildClient({List<String>? requestLog}) {
    return MockClient((http.Request req) async {
      requestLog?.add('${req.method} ${req.url.path}');
      var rawPath = req.url.path;
      if (rawPath.startsWith('/')) rawPath = rawPath.substring(1);
      if (rawPath.endsWith('.json')) {
        rawPath = rawPath.substring(0, rawPath.length - 5);
      }
      final segments = rawPath.split('/').where((s) => s.isNotEmpty).toList();

      const jsonHeaders = {'content-type': 'application/json; charset=utf-8'};
      switch (req.method.toUpperCase()) {
        case 'GET':
          final data = _readPath(segments);
          return http.Response.bytes(
            utf8.encode(jsonEncode(data)),
            200,
            headers: jsonHeaders,
          );
        case 'PUT':
          final decoded = jsonDecode(req.body);
          _writePath(segments, decoded, merge: false);
          return http.Response.bytes(
            utf8.encode(jsonEncode(decoded)),
            200,
            headers: jsonHeaders,
          );
        case 'PATCH':
          final decoded = jsonDecode(req.body);
          _writePath(segments, decoded, merge: true);
          return http.Response.bytes(
            utf8.encode(jsonEncode(decoded)),
            200,
            headers: jsonHeaders,
          );
        case 'DELETE':
          _deletePath(segments);
          return http.Response('null', 200, headers: jsonHeaders);
        default:
          return http.Response('method not allowed', 405);
      }
    });
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('O-1: Student no-signup 6-digit code/QR session', () {
    test('full lifecycle: create -> join -> respond -> aggregate -> regen -> reset -> end', () async {
      final rtdb = _FakeRtdb();
      var nowMs = 1766280000000;
      final service = BodockClassSessionService(
        client: rtdb.buildClient(),
        clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
      );

      final created = await service.createSession(
        schoolCode: '7010057',
        classKey: BodockClassSessionService.buildClassKey(2, 3),
        title: '2학년 3반 수학 퀴즈',
        promptType: BodockClassSessionPromptType.ox,
        question: '피타고라스 정리는 직각삼각형에서 성립한다?',
        preferredJoinCode: '482913',
      );

      expect(created.joinCode, '482913');
      expect(created.isActive, isTrue);
      expect(
        created.joinUrl,
        BodockDomains.studentJoinUrl('482913'),
      );
      expect(created.joinUrl, contains('/join/?code=482913'));

      // Student resolves by 6-digit code with no login
      final lookedUp = await service.fetchSessionByCode('482913');
      expect(lookedUp, isNotNull);
      expect(lookedUp!.sessionId, created.sessionId);

      // Two students join using only seat number / nickname
      nowMs += 1000;
      final s1 = await service.submitStudentJoin(
        schoolCode: created.schoolCode,
        classKey: created.classKey,
        nickname: '12번',
        participantId: 'st_12',
      );
      nowMs += 1000;
      final s2 = await service.submitStudentJoin(
        schoolCode: created.schoolCode,
        classKey: created.classKey,
        nickname: '반짝별',
        participantId: 'st_star',
      );

      // Students submit responses & raise hand
      nowMs += 1000;
      await service.submitStudentResponse(
        schoolCode: created.schoolCode,
        classKey: created.classKey,
        participantId: s1.participantId,
        nickname: s1.nickname,
        promptId: created.prompt.id,
        answer: 'O',
        handRaised: true,
      );
      await service.submitStudentResponse(
        schoolCode: created.schoolCode,
        classKey: created.classKey,
        participantId: s2.participantId,
        nickname: s2.nickname,
        promptId: created.prompt.id,
        answer: 'X',
      );

      final live = await service.fetchSession(created.schoolCode, created.classKey);
      expect(live, isNotNull);
      final summary = BodockClassSessionService.aggregateResponses(live!);
      expect(summary.participantCount, 2);
      expect(summary.responseCount, 2);
      expect(summary.handRaisedCount, 1);
      expect(summary.optionCounts['O'], 1);
      expect(summary.optionCounts['X'], 1);

      // Regenerate code -> old code removed, new code resolves
      nowMs += 1000;
      final regened = await service.regenerateCode(
        session: live,
        nextJoinCode: '771204',
      );
      expect(regened.joinCode, '771204');
      expect(await service.fetchSessionByCode('482913'), isNull);
      expect(await service.fetchSessionByCode('771204'), isNotNull);

      // Reset responses & lower hands
      await service.resetResponses(
        schoolCode: regened.schoolCode,
        classKey: regened.classKey,
        participants: live.participants,
      );
      final afterReset = await service.fetchSession(
        regened.schoolCode,
        regened.classKey,
      );
      final afterResetSummary = BodockClassSessionService.aggregateResponses(
        afterReset!,
      );
      expect(afterResetSummary.responseCount, 0);
      expect(afterResetSummary.handRaisedCount, 0);

      // End session -> status ended and code lookup deleted
      nowMs += 1000;
      final ended = await service.endSession(session: afterReset);
      expect(ended.isActive, isFalse);
      expect(await service.fetchSessionByCode('771204'), isNull);
    });

    test('Track S-2(b): createSession cleans up orphaned old code, unauthenticated lookup reads only public nodes, and expired sessions return null', () async {
      final rtdb = _FakeRtdb();
      final requestedPaths = <String>[];
      var nowMs = 1766280000000;
      final service = BodockClassSessionService(
        client: rtdb.buildClient(requestLog: requestedPaths),
        clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
      );

      final first = await service.createSession(
        schoolCode: '7010057',
        classKey: '2-3',
        preferredJoinCode: '111222',
        authToken: 'teacher-tok',
        teacherUid: 'uid-teacher-1',
      );
      expect(first.joinCode, '111222');

      // Creating a second session for the same class deletes the previous join code
      nowMs += 1000;
      final second = await service.createSession(
        schoolCode: '7010057',
        classKey: '2-3',
        preferredJoinCode: '333444',
        authToken: 'teacher-tok',
        teacherUid: 'uid-teacher-1',
      );
      expect(second.joinCode, '333444');
      expect(await service.fetchSessionByCode('111222'), isNull);

      // Unauthenticated student lookup reads /meta and /active_question, never parent node
      requestedPaths.clear();
      final studentView = await service.fetchSessionByCode('333444');
      expect(studentView, isNotNull);
      expect(studentView!.sessionId, second.sessionId);
      expect(
        requestedPaths,
        contains('GET /class_sessions/7010057/2-3/meta.json'),
      );
      expect(
        requestedPaths,
        contains('GET /class_sessions/7010057/2-3/active_question.json'),
      );
      expect(
        requestedPaths,
        isNot(contains('GET /class_sessions/7010057/2-3.json')),
      );

      // Expired session (past 4h TTL) is rejected
      nowMs += const Duration(hours: 5).inMilliseconds;
      expect(await service.fetchSessionByCode('333444'), isNull);
    });

    test('Track S-2(c): BodockBackupExportService includes MemoDock KV notes under messages_and_notes', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_kv_mod-memo_notes_v1': jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'memo_1',
            'title': '내일 준비물',
            'body': '색연필 지참',
            'pinned': true,
            'colorKey': 'amber',
            'updatedAt': 1766280000000,
          },
        ]),
      });
      final snapshot = await BodockBackupExportService.buildSnapshot();
      final messagesSection =
          snapshot.sections['messages_and_notes'] as Map<String, dynamic>;
      expect(messagesSection.containsKey('bodock_kv_mod-memo_notes_v1'), isTrue);
      expect(snapshot.jsonText, contains('내일 준비물'));
    });

    test('database.rules.json has minimal-privilege class_sessions rules & hosting join page exists', () {
      final repoRoot = Directory.current.path.endsWith('bodock_kernel')
          ? Directory.current.parent.parent
          : Directory.current;

      final rulesFile = File('${repoRoot.path}/database.rules.json');
      expect(rulesFile.existsSync(), isTrue);
      final rulesText = rulesFile.readAsStringSync();
      expect(rulesText.contains('.isMap('), isFalse);
      final decoded = jsonDecode(rulesText) as Map<String, dynamic>;
      final rules = decoded['rules'] as Map<String, dynamic>;
      expect(rules.containsKey('eat_calls'), isTrue);
      expect(rules.containsKey('messages'), isTrue);
      expect(rules.containsKey('class_tasks'), isTrue);
      expect(rules.containsKey('class_sessions'), isTrue);
      expect(rules.containsKey('class_session_codes'), isTrue);

      final joinHtml = File('${repoRoot.path}/hosting/bodock/join/index.html');
      expect(joinHtml.existsSync(), isTrue);
      final htmlText = joinHtml.readAsStringSync();
      expect(htmlText, contains('class_session_codes/'));
      expect(htmlText, contains('6자리 참여 코드'));
      expect(htmlText, contains('prefers-reduced-motion'));
    });
  });

  group('O-2: Classroom helper widgets persistence, confirmation & fallback', () {
    testWidgets('BodockRandomDicePanel persists currentPicks and confirms reset', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BodockRandomDicePanel())),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('bodock_random_pick_button')));
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      final savedRaw = prefs.getString(kBodockRandomDockStateKey);
      expect(savedRaw, isNotNull);
      final savedMap = jsonDecode(savedRaw!) as Map<String, dynamic>;
      expect((savedMap['currentPicks'] as List), isNotEmpty);

      // Tap reset -> confirmation dialog must appear
      await tester.tap(find.byKey(const Key('bodock_random_reset_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodock_random_reset_confirm')), findsOneWidget);

      // Confirm reset
      await tester.tap(find.byKey(const Key('bodock_random_reset_confirm')));
      await tester.pumpAndSettle();
      final afterRaw = prefs.getString(kBodockRandomDockStateKey);
      final afterMap = jsonDecode(afterRaw!) as Map<String, dynamic>;
      expect((afterMap['pickHistory'] as List), isEmpty);
    });

    testWidgets('BodockNoiseMeterPanel shows no-mic fallback controls and persists peakDb', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BodockNoiseMeterPanel())),
      );
      await tester.pumpAndSettle();

      // Tap start on non-web VM -> triggers notice banner + fallback simulation strip
      await tester.tap(find.byKey(const Key('bodock_noise_toggle_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodock_noise_notice_banner')), findsOneWidget);
      expect(find.byKey(const Key('bodock_noise_fallback_panel')), findsOneWidget);

      // Simulate exceedance
      await tester.tap(find.byKey(const Key('bodock_noise_sim_over')));
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(
        prefs.getString('bodock_noise_meter_state_v1')!,
      ) as Map<String, dynamic>;
      expect((saved['overLimitCount'] as num).toInt(), greaterThanOrEqualTo(1));
      expect((saved['peakDb'] as num).toDouble(), greaterThan(65));

      // Reset requires confirmation
      await tester.tap(find.byKey(const Key('bodock_noise_reset_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodock_noise_reset_confirm')), findsOneWidget);
      await tester.tap(find.byKey(const Key('bodock_noise_reset_confirm')));
      await tester.pumpAndSettle();
    });

    testWidgets('BodockTeamScoreboardPanel persists scores and confirms reset', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BodockTeamScoreboardPanel())),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('bodock_scoreboard_plus_0')));
      await tester.pumpAndSettle();
      expect(find.text('1'), findsWidgets);

      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(
        prefs.getString(kBodockScoreboardStateKey)!,
      ) as Map<String, dynamic>;
      expect((saved['scores'] as List).first, 1);

      // Reset asks for confirmation
      await tester.tap(find.byKey(const Key('bodock_scoreboard_reset_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodock_scoreboard_reset_confirm')), findsOneWidget);
      await tester.tap(find.byKey(const Key('bodock_scoreboard_reset_confirm')));
      await tester.pumpAndSettle();

      final after = jsonDecode(
        prefs.getString(kBodockScoreboardStateKey)!,
      ) as Map<String, dynamic>;
      expect((after['scores'] as List).first, 0);
    });
  });

  group('O-3: Store curation facets, favorites & recent modules', () {
    test('store & root registry.json are identical, 38 modules, 0 Codock, enriched with facets', () {
      final repoRoot = Directory.current.path.endsWith('bodock_kernel')
          ? Directory.current.parent.parent
          : Directory.current;

      final storeText = File('${repoRoot.path}/hosting/bodock/store/registry.json')
          .readAsStringSync();
      final rootText = File('${repoRoot.path}/hosting/bodock/registry.json')
          .readAsStringSync();
      expect(storeText, rootText);

      final decoded = jsonDecode(storeText) as Map<String, dynamic>;
      expect(decoded['schemaVersion'], 3);
      final modules = (decoded['modules'] as List).cast<Map<String, dynamic>>();
      expect(modules, hasLength(38));
      final ids = modules.map((m) => m['id'].toString()).toSet();
      expect(ids, hasLength(38));
      for (final mirrorId in const [
        'class-routine-timer',
        'drive-manager',
        'files',
        'pdf-pen',
        'pomodoro-timer',
        'timer-web',
        'oobe',
      ]) {
        expect(ids, contains(mirrorId));
      }
      final oobe = modules.firstWhere((m) => m['id'] == 'oobe');
      expect(oobe['pending'], isTrue);
      expect(oobe['url'], '');
      for (final m in modules) {
        expect(m['id'].toString().toLowerCase(), isNot(contains('codock')));
        expect((m['category'] ?? '').toString().trim(), isNotEmpty);
        expect((m['subjects'] as List?)?.isNotEmpty, isTrue);
        expect((m['gradeBands'] as List?)?.isNotEmpty, isTrue);
        expect((m['lessonPhases'] as List?)?.isNotEmpty, isTrue);
      }
    });

    test('BodockModuleManager persists favorite and recent modules', () async {
      final manager = BodockModuleManager();
      await manager.toggleFavoriteModule('mod-clock');
      await manager.recordRecentModule('mod-randomdock');

      expect(manager.isFavoriteModule('mod-clock'), isTrue);
      expect(manager.recentModuleIds.first, 'randomdock');

      final manager2 = BodockModuleManager();
      await manager2.loadLocalState();
      expect(manager2.isFavoriteModule('clock'), isTrue);
      expect(manager2.recentModuleIds, contains('randomdock'));
    });
  });

  group('O-4: Local backup export (JSON & CSV) excludes auth tokens', () {
    test('exports classroom/teacher data and excludes OAuth/auth secrets', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_teacher_cloud_notes_v1': jsonEncode([
          {'id': 'n1', 'title': '수업 메모', 'body': '2교시 실험 준비', 'updatedAt': 100},
        ]),
        'bodock_teacher_web_assessments_v1': jsonEncode([
          {'id': 'a1', 'title': '수학 수행평가', 'dueDate': '2026-12-25'},
        ]),
        'bodock_favorite_modules_v1': <String>['clock', 'randomdock'],
        // Must be excluded
        'bodock_kv_sys-auth_session_v1': '{"accessToken":"SECRET_TOKEN"}',
        'bodock_kv_sys-auth_teacher_drive_token': 'SECRET_DRIVE_TOKEN',
        'bodock_web_oauth_session_v1': '{"idToken":"SECRET_OAUTH"}',
      });

      final snap = await BodockBackupExportService.buildSnapshot(
        appLabel: 'Bo-dock Test',
      );
      expect(snap.totalItems, greaterThanOrEqualTo(3));
      expect(snap.jsonText, contains('수학 수행평가'));
      expect(snap.jsonText, contains('수업 메모'));
      expect(snap.jsonText, isNot(contains('SECRET_TOKEN')));
      expect(snap.jsonText, isNot(contains('SECRET_DRIVE_TOKEN')));
      expect(snap.jsonText, isNot(contains('SECRET_OAUTH')));

      expect(snap.csvText.startsWith('\uFEFFsection,key,id,title'), isTrue);
      expect(snap.csvText, contains('수학 수행평가'));
      expect(snap.csvText, isNot(contains('SECRET_TOKEN')));
    });
  });
}
