@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R49-01 [X3] VideoDock playlist load race, validation, and title bounds', () {
    testWidgets('a stored playlist is shown and a new video is prepended + persisted', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_video_playlist_v1': jsonEncode(<dynamic>[
          <String, dynamic>{
            'videoId': 'dQw4w9WgXcQ',
            'title': '저장된 수업 영상',
            'watchUrl': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
          },
        ]),
      });
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BodockVideoPlayerPanel())),
      );
      await tester.pump();

      expect(find.text('저장된 수업 영상'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('bodock_video_url_input')),
        'https://youtu.be/abcdefghijk',
      );
      await tester.tap(find.byKey(const Key('bodock_video_play_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('저장된 수업 영상'), findsOneWidget);
      expect(find.text('YouTube 영상 (abcdefghijk)'), findsWidgets);

      final prefs = await SharedPreferences.getInstance();
      await tester.pump(const Duration(milliseconds: 50));
      final stored = prefs.getString('bodock_video_playlist_v1') ?? '';
      expect(stored, contains('abcdefghijk'));
      expect(stored, contains('dQw4w9WgXcQ'));
      // Newest entry is first.
      final decoded = jsonDecode(stored) as List<dynamic>;
      expect((decoded.first as Map)['videoId'], 'abcdefghijk');
    });

    testWidgets('playing before the stored load resolves keeps both entries (no overwrite)', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_video_playlist_v1': jsonEncode(<dynamic>[
          <String, dynamic>{
            'videoId': 'dQw4w9WgXcQ',
            'title': '저장된 수업 영상',
            'watchUrl': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
          },
        ]),
      });
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BodockVideoPlayerPanel())),
      );
      // No pump between mount and play: the SharedPreferences load is still in flight.
      await tester.enterText(
        find.byKey(const Key('bodock_video_url_input')),
        'abcdefghijk',
      );
      await tester.tap(find.byKey(const Key('bodock_video_play_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('저장된 수업 영상'), findsOneWidget);
      expect(find.text('YouTube 영상 (abcdefghijk)'), findsWidgets);
    });

    testWidgets('invalid URL shows a validation error and long titles are capped at 100 chars', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BodockVideoPlayerPanel())),
      );
      await tester.pump();

      await tester.enterText(
        find.byKey(const Key('bodock_video_url_input')),
        'https://example.com/not-a-video',
      );
      await tester.tap(find.byKey(const Key('bodock_video_play_button')));
      await tester.pump();
      expect(find.byKey(const Key('bodock_video_validation_error')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('bodock_video_url_input')),
        'https://youtu.be/abcdefghijk',
      );
      await tester.enterText(
        find.byKey(const Key('bodock_video_title_input')),
        '가' * 140,
      );
      await tester.tap(find.byKey(const Key('bodock_video_play_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final prefs = await SharedPreferences.getInstance();
      final decoded =
          jsonDecode(prefs.getString('bodock_video_playlist_v1') ?? '[]') as List<dynamic>;
      final title = (decoded.first as Map)['title'] as String;
      expect(title.length, lessThanOrEqualTo(101));
      expect(title.endsWith('…'), isTrue);
    });

    test('YouTube parser accepts watch, shorts, embed, live, and rejects junk', () {
      expect(BodockYouTubeUrlParser.parse('https://www.youtube.com/watch?v=dQw4w9WgXcQ')?.videoId,
          'dQw4w9WgXcQ');
      expect(BodockYouTubeUrlParser.parse('https://youtube.com/shorts/abcdefghijk')?.videoId,
          'abcdefghijk');
      expect(BodockYouTubeUrlParser.parse('https://www.youtube-nocookie.com/embed/abcdefghijk')?.videoId,
          'abcdefghijk');
      expect(BodockYouTubeUrlParser.parse('https://youtu.be/abcdefghijk?t=10')?.videoId,
          'abcdefghijk');
      expect(BodockYouTubeUrlParser.parse('https://example.com/watch?v=abcdefghijk'), isNull);
      expect(BodockYouTubeUrlParser.parse(''), isNull);
    });
  });

  group('BDK-R49-02 [X4] SearchDock history merge, query bound, and chip selection', () {
    testWidgets('submitting records a recent query and a stored history is merged, deduped', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_search_history_v1': jsonEncode(<String>['Clock', 'clock', '수업', '  ', '가' * 220]),
      });
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: BodockSearchPanel(manager: manager))),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Stored history is deduped case-insensitively and capped to 200 chars.
      expect(find.text('Clock'), findsOneWidget);
      expect(find.text('수업'), findsOneWidget);

      final field = find.byKey(const Key('bodock_search_input'));
      await tester.enterText(field, '한글 검색어');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.widgetWithText(ActionChip, '한글 검색어'), findsOneWidget);

      // Tapping the recent chip restores text with the caret at the end.
      await tester.tap(find.widgetWithText(ActionChip, '수업'));
      await tester.pump();
      final textField = tester.widget<TextField>(field);
      expect(textField.controller!.text, '수업');
      expect(textField.controller!.selection.baseOffset, 2);

      // Clearing history removes chips.
      await tester.tap(find.byKey(const Key('bodock_search_clear_history')));
      await tester.pump();
      expect(find.widgetWithText(ActionChip, '한글 검색어'), findsNothing);
      expect(find.widgetWithText(ActionChip, '수업'), findsNothing);
    });

    testWidgets('search filters installed apps and shows an empty-state message', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: BodockSearchPanel(manager: manager))),
      );
      await tester.pump();

      await tester.enterText(find.byKey(const Key('bodock_search_input')), 'zzzz-no-match-zzzz');
      await tester.pump();
      expect(find.textContaining('일치하는 교실 앱이 없습니다'), findsOneWidget);
    });
  });

  group('BDK-R49-03 [X5] Classroom identity auth error codes and redaction', () {
    test('redactAuthUrl masks key= and auth= query values', () {
      final masked = BodockClassroomIdentityService.redactAuthUrl(
        'https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=AIzaSyA1234567890123456789012345678901234',
      );
      expect(masked, isNot(contains('AIzaSyA1234567890123456789012345678901234')));
      expect(masked, contains('key=***'));

      final maskedAuth = BodockClassroomIdentityService.redactAuthUrl(
        'https://rtdb.example.com/fcm_tokens/a.json?auth=eyJhbGciOiJub25lIn0.eyJzdWIiOiIxIn0.sig',
      );
      expect(maskedAuth, isNot(contains('eyJhbGciOiJub25lIn0')));
    });

    test('refreshAuthToken marks INVALID_RESPONSE on 200 bodies missing tokens', () async {
      final client = MockClient((request) async => http.Response('{}', 200));
      final svc = BodockClassroomIdentityService(client: client);
      addTearDown(svc.dispose);

      final session = await svc.refreshAuthToken(
        refreshToken: 'rt',
        firebaseApiKey: 'test-key',
      );
      expect(session, isNull);
      expect(svc.lastAuthErrorCode, 'INVALID_RESPONSE');
    });

    test('refreshAuthToken clamps expires_in into 60..86400 seconds', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'id_token': 'id-token',
            'user_id': 'uid-1',
            'refresh_token': 'rt-2',
            'expires_in': '10',
          }),
          200,
        );
      });
      final svc = BodockClassroomIdentityService(client: client);
      addTearDown(svc.dispose);

      final before = DateTime.now().millisecondsSinceEpoch;
      final session = await svc.refreshAuthToken(
        refreshToken: 'rt',
        firebaseApiKey: 'test-key',
      );
      expect(session, isNotNull);
      expect(session!.expiresAtMs - before, greaterThanOrEqualTo(59 * 1000));
      expect(session.expiresAtMs - before, lessThanOrEqualTo(61 * 1000));
    });

    test('refreshAuthToken defaults non-positive expires_in to 3600 seconds', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'id_token': 'id-token',
            'user_id': 'uid-1',
            'expires_in': '0',
          }),
          200,
        );
      });
      final svc = BodockClassroomIdentityService(client: client);
      addTearDown(svc.dispose);

      final before = DateTime.now().millisecondsSinceEpoch;
      final session = await svc.refreshAuthToken(
        refreshToken: 'rt',
        firebaseApiKey: 'test-key',
      );
      expect(session, isNotNull);
      expect(session!.expiresAtMs - before, greaterThanOrEqualTo(3595 * 1000));
    });

    test('network failure during sign-in reports NETWORK_ERROR and never throws', () async {
      final client = MockClient((request) async => throw Exception('offline'));
      final svc = BodockClassroomIdentityService(client: client);
      addTearDown(svc.dispose);

      const identity = BodockClassroomIdentity(
        schoolId: '7010057',
        grade: 2,
        classNum: 1,
      );
      final session = await svc.signInOrSignUp(identity, firebaseApiKey: 'k');
      expect(session, isNull);
      expect(svc.lastAuthErrorCode, 'NETWORK_ERROR');
      expect(svc.isNonRetryableAuthFailure, isFalse);
    });

    test('isNonRetryableAuthFailure covers terminal codes but not invalid refresh token', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'error': <String, dynamic>{'message': 'USER_DISABLED : account disabled'},
          }),
          400,
        );
      });
      final svc = BodockClassroomIdentityService(client: client);
      addTearDown(svc.dispose);

      const identity = BodockClassroomIdentity(
        schoolId: '7010057',
        grade: 2,
        classNum: 1,
      );
      await svc.signInOrSignUp(identity, firebaseApiKey: 'k');
      expect(svc.lastAuthErrorCode, 'USER_DISABLED');
      expect(svc.isNonRetryableAuthFailure, isTrue);

      final refreshClient = MockClient((request) async {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'error': <String, dynamic>{'message': 'INVALID_REFRESH_TOKEN'},
          }),
          400,
        );
      });
      final svc2 = BodockClassroomIdentityService(client: refreshClient);
      addTearDown(svc2.dispose);
      await svc2.refreshAuthToken(refreshToken: 'bad', firebaseApiKey: 'k');
      expect(svc2.lastAuthErrorCode, 'INVALID_REFRESH_TOKEN');
      // Refresh failures still allow the hidden classroom sign-in fallback.
      expect(svc2.isNonRetryableAuthFailure, isFalse);
    });

    test('registerFcmToken rejects non-https bases and malformed tokens without throwing', () async {
      final svc = BodockClassroomIdentityService(
        client: MockClient((request) async => http.Response('{}', 200)),
      );
      addTearDown(svc.dispose);
      const identity = BodockClassroomIdentity(
        schoolId: '7010057',
        grade: 2,
        classNum: 1,
      );
      expect(
        await svc.registerFcmToken(
          identity,
          rtdbBaseUrl: 'http://insecure.example.com',
          fcmToken: 'tok',
          platform: 'android',
        ),
        isFalse,
      );
      expect(
        await svc.registerFcmToken(
          identity,
          rtdbBaseUrl: 'https://rtdb.example.com',
          fcmToken: '   ',
          platform: 'android',
        ),
        isFalse,
      );
    });
  });

  group('BDK-R49-04 [X6] Meal dish parser edge cases', () {
    test('empty and null inputs produce empty dishes', () {
      final empty = BodockMealDishParser.parse(null);
      expect(empty.raw, '');
      expect(empty.name, '');
      expect(empty.allergyCodes, isEmpty);
      final blank = BodockMealDishParser.parse('   ');
      expect(blank.name, '');
      expect(blank.hasAllergens, isFalse);
      expect(BodockMealDishParser.parseNeisMenuString('   '), isEmpty);
      expect(BodockMealDishParser.parseList(<dynamic>[null, '', '  ']), isEmpty);
    });

    test('full-width parentheses and mixed separators are parsed', () {
      final dish = BodockMealDishParser.parse('돈육김치찌개（5, 6.10）');
      expect(dish.name, '돈육김치찌개');
      expect(dish.allergyCodes, <int>[5, 6, 10]);
      expect(dish.allergyNames, <String>['대두', '밀', '돼지고기']);
    });

    test('non-allergen parentheses and out-of-range numbers stay in the dish name', () {
      final volume = BodockMealDishParser.parse('우유(200ml)');
      expect(volume.name, '우유(200ml)');
      expect(volume.allergyCodes, isEmpty);

      final outOfRange = BodockMealDishParser.parse('떡볶이(0.20.25)');
      expect(outOfRange.name, '떡볶이(0.20.25)');
      expect(outOfRange.allergyCodes, isEmpty);
    });

    test('trailing bare codes and duplicate codes are normalized', () {
      final dish = BodockMealDishParser.parse('돈육김치찌개 5.6.9.10.');
      expect(dish.name, '돈육김치찌개');
      expect(dish.allergyCodes, <int>[5, 6, 9, 10]);

      final dup = BodockMealDishParser.parse('쌀밥(1.1.2)');
      expect(dup.allergyCodes, <int>[1, 2]);
    });

    test('NEIS <br/> menu strings split into dishes with upper/lower-case tags', () {
      final dishes = BodockMealDishParser.parseNeisMenuString(
        '쌀밥(1)<BR/>김치찌개 5.6.<br>우유(2)',
      );
      expect(dishes.map((d) => d.name).toList(), <String>['쌀밥', '김치찌개', '우유']);
      expect(dishes[0].allergyCodes, <int>[1]);
      expect(dishes[1].allergyCodes, <int>[5, 6]);
      expect(dishes[2].allergyCodes, <int>[2]);
    });

    test('map entries treat blank name as missing and merge legacy Korean labels', () {
      final fromRaw = BodockMealDishParser.parse(<String, dynamic>{
        'name': '   ',
        'raw': '현미밥(1.5)',
      });
      expect(fromRaw.name, '현미밥');
      expect(fromRaw.allergyCodes, <int>[1, 5]);

      final legacy = BodockMealDishParser.parse(<String, dynamic>{
        'name': '돼지고기(국내산)',
        'allergies': '난류, 우유·대두 999',
        'allergyCodes': <dynamic>[6, '2', 99],
      });
      expect(legacy.allergyCodes, <int>[1, 2, 5, 6]);
    });
  });

  group('BDK-R49-05 [X8] Kernel host API capability allowlist, URL guard, and fallbacks', () {
    test('supportsCapability allowlists known capabilities and rejects unknown/empty', () {
      expect(BodockKernelHostApi.supportedCapabilities, contains('school'));
      expect(BodockKernelHostApi.supportedCapabilities, contains('cloud-core'));
      expect(BodockKernelHostApi.supportedCapabilities, contains('tbp-viewer'));
      expect(BodockKernelHostApi.supportedCapabilities, contains('toast'));

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      final api = BodockKernelHostApi(manager);
      expect(api.supportsCapability('school'), isTrue);
      expect(api.supportsCapability(' SCHOOL '), isTrue);
      expect(api.supportsCapability('cloud-core'), isTrue);
      expect(api.supportsCapability('made-up-capability'), isFalse);
      expect(api.supportsCapability(''), isFalse);
    });

    test('openExternalUrl rejects unsafe schemes before calling the deep-link handler', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      final seen = <String>[];
      manager.syscalls.onOpenDeepLink = (String url, {String? fallbackUrl}) async {
        seen.add(url);
        return true;
      };
      final api = BodockKernelHostApi(manager);
      expect(await api.openExternalUrl('file:///etc/passwd'), isFalse);
      expect(await api.openExternalUrl('javascript:alert(1)'), isFalse);
      expect(await api.openExternalUrl('   '), isFalse);
      expect(seen, isEmpty);
      expect(await api.openExternalUrl('https://bodock.753210.xyz'), isTrue);
      expect(seen, <String>['https://bodock.753210.xyz']);
    });

    test('handleBridgeIpc returns an error envelope when a host call throws', () async {
      final dispatcher = BodockHostApiDispatcher(_ThrowingHostApi());
      final raw = await dispatcher.handleBridgeIpc('school.getProfile', '{}');
      expect(raw, isNotNull);
      final decoded = jsonDecode(raw!) as Map<String, dynamic>;
      expect(decoded['ok'], isFalse);
      expect(decoded['error'], 'ipc_dispatch_failed');
    });

    test('pdf-viewer.saveAnnotations accepts non-numeric currentPage and reports missing path', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      final dispatcher = BodockHostApiDispatcher(BodockKernelHostApi(manager));
      final raw = await dispatcher.handleBridgeIpc(
        'pdf-viewer.saveAnnotations',
        jsonEncode(<String, dynamic>{
          'pdfPath': '',
          'pages': <String, dynamic>{'1': <dynamic>[]},
          'currentPage': '3',
        }),
      );
      expect(raw, isNotNull);
      final decoded = jsonDecode(raw!) as Map<String, dynamic>;
      expect(decoded['ok'], isFalse);
      expect(decoded['error'], 'pdfPath is required');
    });
  });

  group('BDK-R49-06 [X12] Design system brand aliases and header title fallbacks', () {
    test('deprecated drive-manager aliases never resolve to the CloudDock brand', () {
      expect(BodockPluginBrand.isDeprecatedBrandAlias('drive-manager'), isTrue);
      expect(BodockPluginBrand.isDeprecatedBrandAlias('cloud'), isFalse);
      expect(BodockPluginBrand.of('cloud').displayName, 'CloudDock');
      expect(bodockDisplayName('sys-drive'), '클라우드 코어');
      expect(bodockDisplayDescription('cloud'), 'QR 클라우드 · 교과서 · 수업 자료');
    });

    testWidgets('module header falls back to brand name for whitespace-only title/subtitle', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BodockModuleHeader(moduleId: 'clock', title: '   ', subtitle: '  '),
          ),
        ),
      );
      expect(find.text('ClockDock'), findsOneWidget);
      expect(find.text('실시간 시계 · 교시 진행 · 타이머'), findsOneWidget);
    });

    testWidgets('custom title bar omits blank subtitles and keeps callbacks', (tester) async {
      var closed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockCustomTitleBar(
              title: 'ClockDock',
              subtitle: '   ',
              onClose: () => closed = true,
            ),
          ),
        ),
      );
      expect(find.text('ClockDock'), findsOneWidget);
      await tester.tap(find.byKey(const Key('bodock_titlebar_close')));
      await tester.pump();
      expect(closed, isTrue);
    });
  });

  group('BDK-R49-07 [X13] BDM spec alias map invariants', () {
    test('legacyToCanonical values are canonical, unique, and never chain', () {
      final canonicalIds = <String>{
        ...BodockModuleIds.systemModules,
        ...BodockModuleIds.firstPartyModules,
      };
      final keys = BodockModuleIds.legacyToCanonical.keys.toSet();
      for (final entry in BodockModuleIds.legacyToCanonical.entries) {
        expect(canonicalIds, contains(entry.value),
            reason: '${entry.key} maps to a non-canonical id');
        expect(keys.contains(entry.value), isFalse,
            reason: '${entry.key} -> ${entry.value} chains into another legacy key');
        expect(entry.key, entry.key.toLowerCase());
      }
      expect(BodockModuleIds.legacyToCanonical.length, 81);
      expect(BodockModuleIds.systemModules.length, 14);
      expect(BodockModuleIds.firstPartyModules.length, 21);
    });

    test('aliasesFor returns [id, canonical, ...legacyAliases] in priority order', () {
      expect(BodockModuleIds.aliasesFor('mod-clock').take(2).toList(),
          <String>['mod-clock', 'clock']);
      expect(BodockModuleIds.aliasesFor('sys-drive').take(2).toList(),
          <String>['sys-drive', 'cloud-core']);
      expect(BodockModuleIds.aliasesFor('   '), isEmpty);
      expect(BodockModuleIds.canonicalize('MOD-CLOCK'), 'clock');
      expect(BodockModuleIds.canonicalize('unknown-mod'), 'unknown-mod');
    });

    test('isSystemModule is case-insensitive and ignores non-system ids', () {
      expect(BodockModuleIds.isSystemModule('school'), isTrue);
      expect(BodockModuleIds.isSystemModule('SCHOOL'), isTrue);
      expect(BodockModuleIds.isSystemModule('Sys-School'), isTrue);
      expect(BodockModuleIds.isSystemModule('mod-meal'), isFalse);
      expect(BodockModuleIds.isSystemModule(''), isFalse);
    });

    test('parseFileName extracts tier kinds and strips query/fragment', () {
      expect(BodockModKind.parseFileName('a.sys.BDM?v=1'), BodockModKind.sys);
      expect(BodockModKind.parseFileName('b.flutter.bdm#x'), BodockModKind.flutter);
      expect(BodockModKind.parseFileName('c.web.BDM'), BodockModKind.web);
      expect(BodockModKind.parseFileName('c.txt'), isNull);
    });
  });

  group('BDK-R49-08 [X13] Teacher parity services tolerate malformed cache entries', () {
    test('loadLocal skips malformed entries and parses string numbers', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_timetable_adjustments_v1': jsonEncode(<dynamic>[
          'garbage',
          <String, dynamic>{
            'id': 'a',
            'grade': '3',
            'classNo': 2,
            'weekdayIndex': '1',
            'period': '4',
            'subject': '수학',
          },
          <String, dynamic>{'id': 'b', 'grade': 5, 'classNo': 1, 'weekdayIndex': 0, 'period': 2},
        ]),
      });
      final items = await BodockTimetableAdjustmentService.loadLocal();
      expect(items, hasLength(2));
      expect(items.first.grade, 3);
      expect(items.first.classNo, 2);
      expect(items.first.weekdayIndex, 1);
      expect(items.first.period, 4);
      expect(items.first.slotKey, '3_2_1_4');
    });

    test('loadReservations skips malformed entries and parses string numbers', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_special_room_reservations_v1': jsonEncode(<dynamic>[
          42,
          <String, dynamic>{
            'id': 'r1',
            'roomId': 'room_sci',
            'roomName': '과학실',
            'date': '2026-12-28',
            'period': '2',
            'grade': '1',
            'classNo': '3',
            'subject': '과학',
            'teacherName': '김교사',
          },
        ]),
      });
      final list = await BodockSpecialRoomService.loadReservations();
      expect(list, hasLength(1));
      expect(list.first.period, 2);
      expect(list.first.grade, 1);
      expect(list.first.classNo, 3);
    });

    test('meal vote counts parse string values instead of discarding the map', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_meal_votes_v1_2026-12-27': jsonEncode(<String, dynamic>{
          '김치찌개': '3',
          '쌀밥': 2,
          '이상값': null,
        }),
      });
      final votes = await BodockMealVoteService.loadVotesForDate('2026-12-27');
      expect(votes['김치찌개'], 3);
      expect(votes['쌀밥'], 2);
      expect(votes['이상값'], 0);
    });
  });

  group('BDK-R49-09 [X13] Drive write service hardening', () {
    test('ensureFolder tolerates a non-list files field and still creates the folder', () async {
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response('{"files":"oops"}', 200,
              headers: <String, String>{'content-type': 'application/json'});
        }
        if (request.method == 'POST') {
          return http.Response.bytes(
            utf8.encode('{"id":"folder-123","name":"수업 자료"}'),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 404);
      });
      final svc = BodockDriveWriteService(httpClient: client);
      addTearDown(svc.dispose);

      final id = await svc.ensureFolder(folderName: '수업 자료', accessToken: 'tok');
      expect(id, 'folder-123');
    });

    test('direct Google token refresh accepts string expires_in', () async {
      final client = MockClient((request) async {
        if (request.url.host == 'oauth2.googleapis.com') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'access_token': 'at-new',
              'expires_in': '1800',
              'refresh_token': 'rt-new',
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      final svc = BodockDriveWriteService(
        httpClient: client,
        oauthClientId: 'client-id',
        oauthClientSecret: 'client-secret',
      );
      addTearDown(svc.dispose);

      final res = await svc.refreshAccessToken('rt-old');
      expect(res, isNotNull);
      expect(res!.accessToken, 'at-new');
      expect(res.expiresInSeconds, 1800);
      expect(res.refreshToken, 'rt-new');
    });

    test('deleteFile returns false instead of throwing on a transport error', () async {
      final client = MockClient((request) async => throw Exception('offline'));
      final svc = BodockDriveWriteService(httpClient: client);
      addTearDown(svc.dispose);
      expect(await svc.deleteFile(fileId: 'file-1', accessToken: 'tok'), isFalse);
    });

    test('uploadFile decodes a UTF-8 response body for Korean file names', () async {
      final client = MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(jsonEncode(<String, dynamic>{
            'id': 'up-1',
            'name': '수업 자료.pen',
            'mimeType': 'application/octet-stream',
          })),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });
      final svc = BodockDriveWriteService(httpClient: client);
      addTearDown(svc.dispose);

      final res = await svc.uploadFile(
        fileName: '수업 자료.pen',
        bytes: Uint8List.fromList(<int>[1, 2, 3]),
        accessToken: 'tok',
      );
      expect(res.ok, isTrue);
      expect(res.fileId, 'up-1');
      expect(res.name, '수업 자료.pen');
    });
  });

  group('BDK-R49-10 [X13] Kernel update service asset pick and payload tolerance', () {
    test('Windows asset fallback never selects a linux archive', () async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('version.json')) {
          return http.Response('Not Found', 404);
        }
        if (request.url.host == 'api.github.com') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'tag_name': 'v9.9.9',
              'name': 'Bodock v9.9.9',
              'published_at': '2026-12-27T00:00:00Z',
              'body': 'notes',
              'assets': <dynamic>[
                <String, dynamic>{
                  'name': 'bodock-launcher-linux.zip',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/v9.9.9/bodock-launcher-linux.zip',
                },
                <String, dynamic>{
                  'name': 'bodock-launcher-windows.zip',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/v9.9.9/bodock-launcher-windows.zip',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final info = await BodockKernelUpdateService.checkForUpdate(
        edition: 'launcher',
        client: client,
        currentVersionOverride: '0.9.7',
      );
      expect(info, isNotNull);
      expect(info!.assetName, 'bodock-launcher-windows.zip');
      expect(info.downloadUrl, endsWith('bodock-launcher-windows.zip'));
    });

    test('version.json with string buildNumber and malformed downloads does not throw', () async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('version.json')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'latestVersion': '9.9.9',
              'buildNumber': '7',
              'downloads': 'not-a-map',
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final info = await BodockKernelUpdateService.checkForUpdate(
        edition: 'launcher',
        client: client,
        currentVersionOverride: '0.9.7',
      );
      expect(info, isNotNull);
      expect(info!.buildNumber, 7);
      expect(info.downloadUrl, startsWith('https://'));
    });

    test('parseSha256Sums maps bare and prefixed filenames', () {
      final digest = 'a' * 64;
      final parsed = BodockKernelUpdateService.parseSha256Sums(
        '# comment\n$digest  dist/bodock-launcher-windows.zip\n$digest *bodock-launcher-android.apk\n',
      );
      expect(parsed['dist/bodock-launcher-windows.zip'], digest);
      expect(parsed['bodock-launcher-windows.zip'], digest);
      expect(parsed['bodock-launcher-android.apk'], digest);
    });
  });
}

class _ThrowingHostApi implements BodockHostApi {
  @override
  BodockHostMode get hostMode => BodockHostMode.bodockHost;

  @override
  bool supportsCapability(String capability) => true;

  @override
  BodockSchoolHostApi get school => _ThrowingSchoolApi();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ThrowingSchoolApi implements BodockSchoolHostApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('boom');
}
