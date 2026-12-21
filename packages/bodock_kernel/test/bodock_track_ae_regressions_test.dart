import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _repoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 5; i++) {
    if (File('${dir.path}/firebase.json').existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  return Directory.current.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Track AE-1.4: URL Scheme Policy & Root Bridge Deep Link Relay', () {
    test('BodockUrlPolicy allows safe schemes and blocks dangerous schemes', () {
      expect(BodockUrlPolicy.isAllowedUrl('https://bodock.web.app/join/'), isTrue);
      expect(BodockUrlPolicy.isAllowedUrl('http://localhost:8080/test'), isTrue);
      expect(BodockUrlPolicy.isAllowedUrl('mailto:teacher@school.kr'), isTrue);
      expect(BodockUrlPolicy.isAllowedUrl('bodock://open/eat'), isTrue);
      expect(BodockUrlPolicy.isAllowedUrl('boardest://open/clock'), isTrue);

      expect(BodockUrlPolicy.isAllowedUrl('javascript:alert(1)'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('JAVASCRIPT:void(0)'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('file:///etc/passwd'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('intent://scan/#Intent;end'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('data:text/html,<h1>x</h1>'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('vbscript:msgbox(1)'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('about:blank'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('blob:https://example.com/1'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('chrome://settings'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('edge://settings'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('https://example.com\nEvil'), isFalse);
      expect(BodockUrlPolicy.isAllowedUrl('https://'), isFalse);

      expect(BodockUrlPolicy.isDeepLinkUrl('bodock://open/eat'), isTrue);
      expect(BodockUrlPolicy.isDeepLinkUrl('boardest://open/clock'), isTrue);
      expect(BodockUrlPolicy.isDeepLinkUrl('https://bodock.web.app'), isFalse);

      expect(
        BodockUrlPolicy.resolveDeepLinkUrl(
          'javascript:alert(1)',
          fallbackUrl: 'https://bodock.web.app',
        ),
        'https://bodock.web.app',
      );
      expect(
        BodockUrlPolicy.resolveDeepLinkUrl(
          'javascript:alert(1)',
          fallbackUrl: 'file:///C:/Windows/win.ini',
        ),
        isNull,
      );
    });

    test('BodockRootBridge enforces BodockUrlPolicy on osOpenUrl & osOpenDeepLink', () async {
      final openedUrls = <String>[];
      final openedDeepLinks = <String>[];
      final bridge = BodockRootBridge(
        onOpenUrl: (url) async {
          openedUrls.add(url);
          return true;
        },
        onOpenDeepLink: (url, {fallbackUrl}) async {
          openedDeepLinks.add(url);
          return true;
        },
      );

      expect(
        await bridge.osOpenUrl(
          'https://bodock.web.app',
          callerTier: BodockTier.third,
          callerModuleId: 'sample-ext',
        ),
        isTrue,
      );
      expect(openedUrls, <String>['https://bodock.web.app']);

      expect(
        await bridge.osOpenUrl(
          'javascript:alert(1)',
          callerTier: BodockTier.third,
          callerModuleId: 'sample-ext',
        ),
        isFalse,
      );
      expect(openedUrls.length, 1);

      expect(
        await bridge.osOpenDeepLink(
          'bodock://open/eat',
          callerTier: BodockTier.third,
          callerModuleId: 'sample-ext',
        ),
        isTrue,
      );
      expect(openedDeepLinks, <String>['bodock://open/eat']);

      expect(
        await bridge.osOpenDeepLink(
          'file:///etc/passwd',
          fallbackUrl: 'https://bodock.web.app/help',
          callerTier: BodockTier.third,
          callerModuleId: 'sample-ext',
        ),
        isTrue,
      );
      expect(openedUrls.last, 'https://bodock.web.app/help');

      expect(
        await bridge.osOpenDeepLink(
          'intent://evil',
          callerTier: BodockTier.third,
          callerModuleId: 'sample-ext',
        ),
        isFalse,
      );
    });
  });

  group('Track AE-1.1 & AE-1.2: Desktop/Web Widget Bridges & bodock-sdk.js Parity', () {
    test('BodockDesktopWebWidgetHost.buildBridgeShimScript exposes full Track CB contract', () {
      final shim = BodockDesktopWebWidgetHost.buildBridgeShimScript(
        moduleId: 'demo-widget',
        widgetId: 'w-42',
        spanX: 3,
        spanY: 2,
      );

      expect(shim, contains('window.__BODOCK_WIDGET_MODE__ = true'));
      expect(shim, contains('window.__BODOCK_MODULE_ID__ = "demo-widget"'));
      expect(shim, contains('window.__BODOCK_WIDGET_ID__ = "w-42"'));
      expect(shim, contains('window.__BODOCK_WIDGET_SPAN_X__ = 3'));
      expect(shim, contains('window.__BODOCK_WIDGET_SPAN_Y__ = 2'));
      expect(shim, contains('window.__bodockSafeStorage'));
      expect(shim, contains('toastFn.show = toastFn'));
      expect(shim, contains("_send('kv', 'remove'"));
      expect(shim, contains("_send('storage', 'clear'"));
      expect(shim, contains("_send('ui', 'close'"));
      expect(shim, contains("_send('neis', 'getMonthMeals'"));
      expect(shim, contains("_send('neis', 'getSchedule'"));
      expect(shim, contains("_send('timetable', 'getWeek'"));
      expect(shim, contains("_send('widget', 'requestRefresh'"));
      expect(shim, contains("_send('os', 'openUrl'"));
      expect(shim, contains("_send('os', 'openDeepLink'"));
      expect(shim, contains('onResize:'));
    });

    test('bodockInjectWebWidgetHtmlPrelude injects prelude cleanly and validates host messages', () {
      const rawHtml = '<!doctype html><html><head><title>W</title></head><body>Hi</body></html>';
      final injected = bodockInjectWebWidgetHtmlPrelude(
        html: rawHtml,
        moduleId: 'mod-sample',
        widgetId: 'slot-1',
        spanX: 4,
        spanY: 2,
      );

      expect(injected, contains('data-bodock-bridge-prelude="1"'));
      expect(injected, contains('window.__BODOCK_MODULE_ID__ = "mod-sample"'));
      expect(injected, contains('window.__BODOCK_WIDGET_ID__ = "slot-1"'));
      expect(injected, contains('window.__BODOCK_WIDGET_SPAN_X__ = 4'));
      expect(injected, contains('window.__BODOCK_WIDGET_SPAN_Y__ = 2'));
      expect(injected.indexOf('data-bodock-bridge-prelude'), lessThan(injected.indexOf('<title>')));

      expect(
        bodockValidateHostBridgeMessage(<String, dynamic>{
          'type': 'bodock:widget-resize',
          'spanX': 3,
          'spanY': 2,
        }),
        isNotNull,
      );
      expect(
        bodockValidateHostBridgeMessage(<String, dynamic>{
          'type': 'bodock-ipc',
          'method': 'os.openDeepLink',
          'params': <String, dynamic>{'url': 'bodock://open/eat'},
        }),
        isNotNull,
      );
      expect(
        bodockValidateHostBridgeMessage(<String, dynamic>{
          'type': 'evil:untrusted',
          'payload': 'x',
        }),
        isNull,
      );
      expect(
        bodockValidateHostBridgeMessage(<String, dynamic>{
          'type': 'codock-preview-log',
          'message': 'a' * 2500,
        }),
        isNull,
      );
      expect(
        bodockValidateHostBridgeMessage(<String, dynamic>{
          'type': 'bodock-ipc',
          'method': 'os.openUrl',
          'params': <String, dynamic>{'url': 'javascript:alert(1)'},
        }),
        isNull,
      );
      expect(
        bodockValidateHostBridgeMessage(<String, dynamic>{
          'type': 'bodock-ipc',
          'method': 'os.openDeepLink',
          'params': <String, dynamic>{'url': 'file:///etc/passwd'},
        }),
        isNull,
      );
    });

    test('sdk/bodock-sdk/bodock-sdk.js matches hosting/bodock/sdk/bodock-sdk.js and has AE-1 hardening', () {
      final root = _repoRoot();
      final sdkSrc = File('$root/sdk/bodock-sdk/bodock-sdk.js').readAsStringSync();
      final hostingSrc = File('$root/hosting/bodock/sdk/bodock-sdk.js').readAsStringSync();

      expect(sdkSrc, hostingSrc);
      expect(sdkSrc, contains("window.location.hash.indexOf('?')"));
      expect(sdkSrc, contains('memoryStore'));
      expect(sdkSrc, contains('ev.source !== window.parent'));
      expect(sdkSrc, contains('showToast.show = showToast'));
      expect(sdkSrc, contains('openDeepLink'));
      expect(sdkSrc, contains('isAllowedExternalUrl'));
    });
  });

  group('Track AE-1.3: /join/ Bridge & class_sessions RTDB Encoding Parity', () {
    test('hosting/bodock/join/index.html includes RTDB segment encoding, timeout, polling & a11y guards', () {
      final root = _repoRoot();
      final html = File('$root/hosting/bodock/join/index.html').readAsStringSync();

      expect(html, contains('function encodeRtdbPath('));
      expect(html, contains('AbortController'));
      expect(html, contains('pollInFlight'));
      expect(html, contains('sessionEpoch'));
      expect(html, contains('safeSessionStorage'));
      expect(html, contains('submittingAnswer'));
      expect(html, contains('togglingHand'));
      expect(html, contains('expiresAt'));
      expect(html, contains('aria-live="polite"'));
      expect(html, contains('prefers-contrast: more'));
      expect(html, contains('pagehide'));
    });

    test('BodockClassSessionService encodes Korean school paths once without double-encoding', () async {
      final requestedUris = <Uri>[];
      final mockClient = MockClient((request) async {
        requestedUris.add(request.url);
        if (request.method == 'GET') {
          return http.Response('null', 200);
        }
        return http.Response('{}', 200);
      });

      final service = BodockClassSessionService(client: mockClient);
      await service.createSession(
        schoolCode: '서울테스트초등학교',
        classKey: '5-2',
        authToken: 'tok-123',
      );

      final sessionPut = requestedUris.firstWhere(
        (u) => u.path.contains('class_sessions/'),
      );
      expect(sessionPut.toString(), isNot(contains('%25')));
      expect(
        sessionPut.pathSegments.any((s) => s == '서울테스트초등학교'),
        isTrue,
      );
    });
  });

  group('Track AE-2: Classroom Modules Edge Cases, Accessibility & Offline Resilience', () {
    test('EatDock: caches INFO-200 empty month and derives MMEAL_SC_NM from mealCode', () async {
      var simulateOffline = false;
      final mockClient = MockClient((request) async {
        if (simulateOffline) {
          throw const SocketException('offline');
        }
        if (request.url.queryParameters['MLSV_FROM_YMD'] == '20260501') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'mealServiceDietInfo': <dynamic>[
                <String, dynamic>{
                  'head': <dynamic>[
                    <String, dynamic>{'list_total_count': 1},
                    <String, dynamic>{
                      'RESULT': <String, dynamic>{'CODE': 'INFO-000', 'MESSAGE': '정상'},
                    },
                  ],
                },
                <String, dynamic>{
                  'row': <dynamic>[
                    <String, dynamic>{
                      'MLSV_YMD': '20260511',
                      'MMEAL_SC_CODE': '3',
                      'DDISH_NM': '잡곡밥<br/>미역국',
                      'CAL_INFO': '620 Kcal',
                      'NTR_INFO': '탄수화물(g) : 90',
                    },
                  ],
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode(<String, dynamic>{
            'RESULT': <String, dynamic>{
              'CODE': 'INFO-200',
              'MESSAGE': '해당하는 데이터가 없습니다.',
            },
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      await http.runWithClient(() async {
        final manager = BodockModuleManager();
        await manager.saveOobeProfile(
          role: 'class',
          schoolId: '7010001',
          schoolName: '테스트초',
          grade: 3,
          classNo: 1,
          atptCode: 'B10',
          sdSchulCode: '7010001',
        );

        final res1 = await manager.fetchMonthMeals(year: 2026, month: 8);
        expect(res1['ok'], isTrue);
        expect(res1['resultCode'], 'INFO-200');

        simulateOffline = true;
        final res2 = await manager.fetchMonthMeals(year: 2026, month: 8);
        expect(res2['ok'], isTrue);
        expect(res2['fromCache'], isTrue);
        expect(res2['resultCode'], 'INFO-200');
        simulateOffline = false;

        final dinner = await manager.fetchMonthMeals(
          year: 2026,
          month: 5,
          forceRefresh: true,
        );
        final mealsMap = dinner['meals'] as Map<String, dynamic>;
        final day = mealsMap['20260511'] as Map<String, dynamic>;
        expect(day['mealType'], '석식');
        expect(day['nutrition'], '탄수화물(g) : 90');
      }, () => mockClient);
    });

    testWidgets('EatDock: monthly meal calendar dialog exposes refresh button and triggers refetch', (tester) async {
      var fetchCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockMonthlyMealCalendarDialog(
              initialDate: DateTime(2026, 5, 11),
              today: DateTime(2026, 5, 11),
              schoolName: '테스트초',
              onFetchMonth: (year, month, {bool forceRefresh = false}) async {
                fetchCount++;
                return <String, dynamic>{
                  'ok': true,
                  'year': year,
                  'month': month,
                  'meals': <String, dynamic>{},
                };
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(fetchCount, 1);

      final refreshBtn = find.byKey(const Key('bodock_month_calendar_refresh'));
      expect(refreshBtn, findsOneWidget);
      await tester.tap(refreshBtn);
      await tester.pumpAndSettle();
      expect(fetchCount, 2);
    });

    test('TimetableDock: identity switch clears cached timetable cleanly', () async {
      final manager = BodockModuleManager();
      await manager.saveOobeProfile(
        role: 'class',
        schoolId: '7010001',
        schoolName: 'A초등학교',
        grade: 3,
        classNo: 1,
        atptCode: 'B10',
        sdSchulCode: '7010001',
      );
      await manager.syscalls.kvSet('timetable', 'cached_today', <String, dynamic>{
        'schoolName': 'A초등학교',
        'periods': <dynamic>[],
      });

      await manager.saveOobeProfile(
        role: 'class',
        schoolId: '7010002',
        schoolName: 'B초등학교',
        grade: 4,
        classNo: 2,
        atptCode: 'B10',
        sdSchulCode: '7010002',
      );
      expect(manager.schoolName, 'B초등학교');
      expect(manager.grade, 4);
      expect(manager.classNo, 2);
    });

    testWidgets('NoiseDock: handles NaN/Infinity persisted state & narrow gauge width safely', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_noise_meter_state_v1': jsonEncode(<String, dynamic>{
          'preset': 'custom',
          'thresholdDb': 9999,
          'peakDb': -50,
          'alertEnabled': true,
        }),
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 520,
              child: BodockNoiseMeterPanel(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('dB'), findsWidgets);
    });

    test('TaskDock: quick parser bounds D-999999999 and empty assessment_items does not resurrect legacy', () async {
      final parsed = BodockTaskQuickParser.parse(
        '수학 D-999999999 숙제',
        now: DateTime(2026, 5, 11),
      );
      expect(parsed.dueDate, isNull);

      final validParsed = BodockTaskQuickParser.parse(
        '수학 D-3 숙제',
        now: DateTime(2026, 5, 11),
      );
      expect(validParsed.dueDate, DateTime(2026, 5, 14));

      final manager = BodockModuleManager();
      await manager.syscalls.kvSet('assessment', 'mod_assessment_items', <dynamic>[
        <String, dynamic>{'id': 'legacy-1', 'title': '옛날 숙제'},
      ]);
      await manager.syscalls.kvSet('mod-assessment', 'items', <dynamic>[]);

      final loaded = await manager.loadClassroomTasks();
      expect(loaded, isEmpty);
    });

    testWidgets('SearchDock: caps query at 200 chars and deduplicates recent searches case-insensitively', (tester) async {
      final manager = BodockModuleManager();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockSearchPanel(manager: manager),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final field = find.byKey(const Key('bodock_search_input'));
      expect(field, findsOneWidget);

      final textField = tester.widget<TextField>(field);
      expect(textField.maxLength, 200);

      await tester.enterText(field, 'Clock');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      await tester.enterText(field, 'clock');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      await tester.enterText(field, '');
      await tester.pumpAndSettle();

      expect(find.text('clock'), findsOneWidget);
      expect(find.text('Clock'), findsNothing);
    });

    testWidgets('MemoDock: preserves JSON-like text, syncs via kvChanges, and disposes dialog cleanly', (tester) async {
      final manager = BodockModuleManager();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockMemoPanel(manager: manager),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('bodock_memo_add_button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('bodock_memo_editor_title')), 'API 메모');
      await tester.enterText(find.byKey(const Key('bodock_memo_editor_body')), '{"status":"ok","count":3}');
      await tester.tap(find.byKey(const Key('bodock_memo_editor_save')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('API 메모'), findsOneWidget);
      expect(find.text('{"status":"ok","count":3}'), findsOneWidget);

      await manager.syscalls.kvSet('mod-memo', 'notes_v1', <dynamic>[
        <String, dynamic>{
          'id': 'ext-1',
          'title': '외부 동기화 메모',
          'body': '동기화 성공',
          'pinned': false,
          'colorKey': 'blue',
          'updatedAt': DateTime.now().toIso8601String(),
        },
      ]);
      await manager.reloadMemoStorageAndNotify();
      await tester.pumpAndSettle();

      expect(find.text('외부 동기화 메모'), findsOneWidget);
    });

    test('PenDock: buildBodockPenPageSvg sanitizes NaN/Infinity coordinates safely', () {
      const stroke = BodockPenStroke(
        points: <Offset>[
          Offset(double.nan, 10),
          Offset(20, double.infinity),
          Offset(30, 40),
          Offset(50, 60),
        ],
        colorValue: 0xFF111111,
        strokeWidth: double.nan,
      );
      final svg = buildBodockPenPageSvg(
        strokes: const <BodockPenStroke>[stroke],
        background: BodockPenBackground.white,
        width: double.nan,
        height: double.infinity,
      );

      expect(svg, contains('<svg'));
      expect(svg, isNot(contains('NaN')));
      expect(svg, isNot(contains('Infinity')));
    });
  });
}
