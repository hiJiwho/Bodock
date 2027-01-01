import 'dart:async';
import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _ScriptedNeisClient extends http.BaseClient {
  _ScriptedNeisClient(this.handler);

  final FutureOr<http.Response> Function(Uri uri, int callIndex) handler;
  final List<Uri> requestedUris = <Uri>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final idx = requestedUris.length;
    requestedUris.add(request.url);
    final resp = await handler(request.url, idx);
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(resp.body)),
      resp.statusCode,
      headers: resp.headers,
    );
  }
}

class _ControllableOobeManager extends BodockModuleManager {
  _ControllableOobeManager({
    this.lookupHandler,
    this.teacherLoginHandler,
    this.mockTeacherEmail = '',
  });

  final Future<List<BodockSchoolLookupResult>> Function(String query)?
      lookupHandler;
  final Future<BodockTeacherAuthResult> Function()? teacherLoginHandler;
  final String mockTeacherEmail;

  int lookupCalls = 0;
  int teacherLoginCalls = 0;

  @override
  String get teacherEmail =>
      mockTeacherEmail.isNotEmpty ? mockTeacherEmail : super.teacherEmail;

  @override
  Future<List<BodockSchoolLookupResult>> lookupSchoolsByName(
    String query,
  ) async {
    lookupCalls++;
    if (lookupHandler != null) {
      return lookupHandler!(query);
    }
    return super.lookupSchoolsByName(query);
  }

  @override
  Future<BodockTeacherAuthResult> startTeacherGoogleLogin({
    String? loginPortalBaseUrl,
    Duration timeout = const Duration(minutes: 3),
  }) async {
    teacherLoginCalls++;
    if (teacherLoginHandler != null) {
      return teacherLoginHandler!();
    }
    return const BodockTeacherAuthResult(
      success: false,
      error: 'cancelled',
    );
  }
}

http.Response _jsonResp(Object body, {int status = 200}) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: const <String, String>{
      'content-type': 'application/json; charset=utf-8',
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('NEIS lookupSchoolsByName protocol & validation', () {
    test('1. INFO-200 returns empty list without throwing', () async {
      final client = _ScriptedNeisClient((uri, _) {
        return _jsonResp({
          'RESULT': {
            'CODE': 'INFO-200',
            'MESSAGE': '해당하는 데이터가 없습니다.',
          },
        });
      });
      final manager = BodockModuleManager()..neisHttpClientOverride = client;
      addTearDown(manager.dispose);

      final res = await manager.lookupSchoolsByName('zztest123');
      expect(res, isEmpty);
      expect(client.requestedUris, hasLength(1));
      expect(client.requestedUris.first.queryParameters['SCHUL_NM'], 'zztest123');
      expect(client.requestedUris.first.queryParameters['KEY'], isNotEmpty);
    });

    test('2. Non-2xx HTTP status throws BodockNeisLookupException(kind: http)',
        () async {
      final client = _ScriptedNeisClient((uri, _) {
        return http.Response('Service Unavailable', 503);
      });
      final manager = BodockModuleManager()..neisHttpClientOverride = client;
      addTearDown(manager.dispose);

      await expectLater(
        () => manager.lookupSchoolsByName('양동중학교'),
        throwsA(
          isA<BodockNeisLookupException>()
              .having((e) => e.kind, 'kind', 'http')
              .having((e) => e.statusCode, 'statusCode', 503),
        ),
      );
      expect(client.requestedUris, hasLength(1));
    });

    test('3. NEIS API error (ERROR-290) throws BodockNeisLookupException(kind: api)',
        () async {
      final client = _ScriptedNeisClient((uri, _) {
        return _jsonResp({
          'RESULT': {
            'CODE': 'ERROR-290',
            'MESSAGE': '인증키가 유효하지 않습니다.',
          },
        });
      });
      final manager = BodockModuleManager()..neisHttpClientOverride = client;
      addTearDown(manager.dispose);

      await expectLater(
        () => manager.lookupSchoolsByName('양동중학교'),
        throwsA(
          isA<BodockNeisLookupException>()
              .having((e) => e.kind, 'kind', 'api')
              .having((e) => e.apiCode, 'apiCode', 'ERROR-290'),
        ),
      );
    });

    test('4. Non-JSON response throws BodockNeisLookupException(kind: parse)',
        () async {
      final client = _ScriptedNeisClient((uri, _) {
        return http.Response('<html><body>502 Bad Gateway</body></html>', 200);
      });
      final manager = BodockModuleManager()..neisHttpClientOverride = client;
      addTearDown(manager.dispose);

      await expectLater(
        () => manager.lookupSchoolsByName('양동중학교'),
        throwsA(
          isA<BodockNeisLookupException>()
              .having((e) => e.kind, 'kind', 'parse'),
        ),
      );
    });

    test('5. retries: 0 sends only 1 request when transport fails', () async {
      final client = _ScriptedNeisClient((uri, _) {
        throw http.ClientException('DNS SERVFAIL', uri);
      });
      final manager = BodockModuleManager()..neisHttpClientOverride = client;
      addTearDown(manager.dispose);

      await expectLater(
        () => manager.lookupSchoolsByName('양동중학교'),
        throwsA(isA<http.ClientException>()),
      );
      expect(client.requestedUris, hasLength(1));
    });

    test('6. validates 6~10 digit school code and [A-Z][0-9]{2} office code',
        () async {
      final client = _ScriptedNeisClient((uri, _) {
        return _jsonResp({
          'schoolInfo': [
            {
              'head': [
                {'list_total_count': 4},
                {'RESULT': {'CODE': 'INFO-000', 'MESSAGE': '정상 처리되었습니다.'}},
              ],
            },
            {
              'row': [
                // Missing SD_SCHUL_CODE: must be skipped, never fall back to query
                {
                  'ATPT_OFCDC_SC_CODE': 'B10',
                  'SCHUL_NM': '잘못된학교1',
                },
                // Non-numeric SD_SCHUL_CODE: skipped
                {
                  'ATPT_OFCDC_SC_CODE': 'B10',
                  'SD_SCHUL_CODE': 'abc1234',
                  'SCHUL_NM': '잘못된학교2',
                },
                // Invalid office code: skipped
                {
                  'ATPT_OFCDC_SC_CODE': '123',
                  'SD_SCHUL_CODE': '7081508',
                  'SCHUL_NM': '잘못된학교3',
                },
                // Valid row
                {
                  'ATPT_OFCDC_SC_CODE': 'B10',
                  'SD_SCHUL_CODE': '7081508',
                  'SCHUL_NM': '양동중학교',
                  'SCHUL_KND_SC_NM': '중학교',
                  'ATPT_OFCDC_SC_NM': '서울특별시교육청',
                },
              ],
            },
          ],
        });
      });
      final manager = BodockModuleManager()..neisHttpClientOverride = client;
      addTearDown(manager.dispose);

      final res = await manager.lookupSchoolsByName('양동중학교');
      expect(res, hasLength(1));
      expect(res.first.sdSchulCode, '7081508');
      expect(res.first.atptCode, 'B10');
      expect(res.first.schoolName, '양동중학교');
    });

    test('7. numeric 6~10 digit query uses SD_SCHUL_CODE parameter', () async {
      final client = _ScriptedNeisClient((uri, _) {
        return _jsonResp({
          'schoolInfo': [
            {
              'head': [
                {'list_total_count': 1},
                {'RESULT': {'CODE': 'INFO-000', 'MESSAGE': '정상 처리되었습니다.'}},
              ],
            },
            {
              'row': [
                {
                  'ATPT_OFCDC_SC_CODE': 'B10',
                  'SD_SCHUL_CODE': '7081508',
                  'SCHUL_NM': '양동중학교',
                },
              ],
            },
          ],
        });
      });
      final manager = BodockModuleManager()..neisHttpClientOverride = client;
      addTearDown(manager.dispose);

      final res = await manager.lookupSchoolsByName('7081508');
      expect(res, hasLength(1));
      expect(client.requestedUris.first.queryParameters['SD_SCHUL_CODE'], '7081508');
      expect(client.requestedUris.first.queryParameters.containsKey('SCHUL_NM'), isFalse);
    });

    test('8. paginates across multiple pages using list_total_count and deduplicates',
        () async {
      final client = _ScriptedNeisClient((uri, _) {
        final pIndex = int.parse(uri.queryParameters['pIndex'] ?? '1');
        if (pIndex == 1) {
          final page1Rows = List.generate(
            100,
            (i) => {
              'ATPT_OFCDC_SC_CODE': 'B10',
              'SD_SCHUL_CODE': '${7000000 + i}',
              'SCHUL_NM': '중앙초등학교 $i',
            },
          );
          return _jsonResp({
            'schoolInfo': [
              {
                'head': [
                  {'list_total_count': 102},
                  {'RESULT': {'CODE': 'INFO-000', 'MESSAGE': '정상 처리되었습니다.'}},
                ],
              },
              {'row': page1Rows},
            ],
          });
        }
        return _jsonResp({
          'schoolInfo': [
            {
              'head': [
                {'list_total_count': 102},
                {'RESULT': {'CODE': 'INFO-000', 'MESSAGE': '정상 처리되었습니다.'}},
              ],
            },
            {
              'row': [
                // Duplicate of row 0 from page 1
                {
                  'ATPT_OFCDC_SC_CODE': 'B10',
                  'SD_SCHUL_CODE': '7000000',
                  'SCHUL_NM': '중앙초등학교 0',
                },
                {
                  'ATPT_OFCDC_SC_CODE': 'C10',
                  'SD_SCHUL_CODE': '7150001',
                  'SCHUL_NM': '중앙초등학교 부산',
                },
                {
                  'ATPT_OFCDC_SC_CODE': 'J10',
                  'SD_SCHUL_CODE': '7530002',
                  'SCHUL_NM': '중앙초등학교 경기',
                },
              ],
            },
          ],
        });
      });
      final manager = BodockModuleManager()..neisHttpClientOverride = client;
      addTearDown(manager.dispose);

      final res = await manager.lookupSchoolsByName('중앙초');
      expect(client.requestedUris, hasLength(2));
      expect(client.requestedUris[0].queryParameters['pIndex'], '1');
      expect(client.requestedUris[1].queryParameters['pIndex'], '2');
      expect(res, hasLength(102));
    });

    test('9. lookupSchoolById separates INFO-200 not-found from HTTP/API errors',
        () async {
      final apiErrClient = _ScriptedNeisClient((uri, _) {
        return _jsonResp({
          'RESULT': {'CODE': 'ERROR-337', 'MESSAGE': '일별 트래픽 제한 초과'},
        });
      });
      final manager = BodockModuleManager()..neisHttpClientOverride = apiErrClient;
      addTearDown(manager.dispose);

      final res = await manager.lookupSchoolById('양동중학교');
      expect(res.found, isFalse);
      expect(res.error, contains('ERROR-337'));
    });
  });

  group('OOBE Step 2/3 NEIS guard, mutual exclusion & responsive regressions', () {
    Future<void> pumpOobeStep2(
      WidgetTester tester,
      BodockModuleManager manager, {
      String presetId = 'class',
      Size size = const Size(1280, 1000),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: BodockOobeFallback(
            manager: manager,
            presetId: presetId,
            title: 'Bodock',
            onReady: () {},
            skipRemoteBootstrap: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final step1Btn = find.text(
        presetId == 'teacher' ? '교사 모드로 계속' : '교실 모드로 계속',
      );
      await tester.ensureVisible(step1Btn);
      await tester.tap(step1Btn);
      await tester.pumpAndSettle();
      expect(find.textContaining('STEP 2 / 3'), findsOneWidget);
    }

    testWidgets(
      '10. zztest123 failure blocks advancing even after manually typing school name',
      (tester) async {
        final manager = _ControllableOobeManager(
          lookupHandler: (_) async => const [],
        );
        addTearDown(manager.dispose);
        await pumpOobeStep2(tester, manager);

        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), 'zztest123');
        await tester.pumpAndSettle();

        await tester.tap(find.text('학교 조회'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('oobe-step2-school-error-banner')), findsOneWidget);

        // Manually type school display name
        await tester.enterText(fields.at(1), '임의학교명');
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('oobe-step2-next-btn')));
        await tester.tap(find.byKey(const Key('oobe-step2-next-btn')));
        await tester.pumpAndSettle();

        // Must stay on STEP 2 and NOT enter STEP 3
        expect(find.textContaining('STEP 2 / 3'), findsOneWidget);
        expect(find.textContaining('STEP 3 / 3'), findsNothing);
      },
    );

    testWidgets(
      '11. zztest123 failure blocks advancing even after enabling dedicatedRoom & roomId',
      (tester) async {
        final manager = _ControllableOobeManager(
          lookupHandler: (_) async => const [],
        );
        addTearDown(manager.dispose);
        await pumpOobeStep2(tester, manager);

        await tester.enterText(find.byType(TextField).at(0), 'zztest123');
        await tester.pumpAndSettle();

        final sw = find.byType(Switch);
        await tester.ensureVisible(sw);
        await tester.tap(sw);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).at(2), 'music1');
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('oobe-step2-next-btn')));
        await tester.tap(find.byKey(const Key('oobe-step2-next-btn')));
        await tester.pumpAndSettle();

        expect(find.textContaining('STEP 2 / 3'), findsOneWidget);
        expect(find.textContaining('STEP 3 / 3'), findsNothing);
      },
    );

    testWidgets(
      '12. duplicate schools require explicit selection before advancing to STEP 3',
      (tester) async {
        final manager = _ControllableOobeManager(
          lookupHandler: (_) async => const [
            BodockSchoolLookupResult(
              found: true,
              schoolId: '7010001',
              schoolName: '중앙중학교',
              atptCode: 'B10',
              sdSchulCode: '7010001',
              officeName: '서울특별시교육청',
              schoolKind: '중학교',
            ),
            BodockSchoolLookupResult(
              found: true,
              schoolId: '7150002',
              schoolName: '중앙중학교',
              atptCode: 'C10',
              sdSchulCode: '7150002',
              officeName: '부산광역시교육청',
              schoolKind: '중학교',
            ),
          ],
        );
        addTearDown(manager.dispose);
        await pumpOobeStep2(tester, manager);

        await tester.enterText(find.byType(TextField).at(0), '중앙중학교');
        await tester.tap(find.text('학교 조회'));
        await tester.pumpAndSettle();

        // Trying Next without selecting must remain on STEP 2
        await tester.ensureVisible(find.byKey(const Key('oobe-step2-next-btn')));
        await tester.tap(find.byKey(const Key('oobe-step2-next-btn')));
        await tester.pumpAndSettle();
        expect(find.textContaining('STEP 2 / 3'), findsOneWidget);
        expect(find.textContaining('STEP 3 / 3'), findsNothing);

        // Explicitly select the Busan candidate
        await tester.ensureVisible(find.textContaining('부산광역시교육청'));
        await tester.tap(find.textContaining('부산광역시교육청'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('oobe-step2-next-btn')));
        await tester.tap(find.byKey(const Key('oobe-step2-next-btn')));
        await tester.pumpAndSettle();

        expect(find.textContaining('STEP 3 / 3'), findsOneWidget);
        expect(find.textContaining('NEIS 코드(7150002)'), findsOneWidget);
      },
    );

    testWidgets(
      '13. editing search query clears previous resolved school name and NEIS codes',
      (tester) async {
        final manager = _ControllableOobeManager(
          lookupHandler: (q) async {
            if (q == '양동중학교') {
              return const [
                BodockSchoolLookupResult(
                  found: true,
                  schoolId: '7081508',
                  schoolName: '양동중학교',
                  atptCode: 'B10',
                  sdSchulCode: '7081508',
                ),
              ];
            }
            return const [];
          },
        );
        addTearDown(manager.dispose);
        await pumpOobeStep2(tester, manager);

        final searchField = find.byType(TextField).at(0);
        await tester.enterText(searchField, '양동중학교');
        await tester.tap(find.text('학교 조회'));
        await tester.pumpAndSettle();
        expect(find.textContaining('7081508'), findsWidgets);

        // Modify query -> stale resolved school name & badge must disappear
        await tester.enterText(searchField, 'zztest123');
        await tester.pumpAndSettle();
        expect(find.textContaining('NEIS · Bodock 학교 연동 완료'), findsNothing);
        final nameField = tester.widget<TextField>(find.byType(TextField).at(1));
        expect(nameField.controller?.text, isEmpty);
      },
    );

    testWidgets(
      '14. OAuth login and NEIS school lookup are mutually exclusive',
      (tester) async {
        final lookupCompleter = Completer<List<BodockSchoolLookupResult>>();
        final loginCompleter = Completer<BodockTeacherAuthResult>();
        final manager = _ControllableOobeManager(
          lookupHandler: (_) => lookupCompleter.future,
          teacherLoginHandler: () => loginCompleter.future,
        );
        addTearDown(manager.dispose);
        await pumpOobeStep2(tester, manager, presetId: 'teacher');

        // Start NEIS lookup and leave it pending
        await tester.enterText(find.byType(TextField).at(0), '양동중학교');
        await tester.tap(find.text('학교 조회'));
        await tester.pump();

        // While lookup is active, tapping Google Login must be disabled (0 calls)
        await tester.tap(find.text('Google 계정으로 교사 로그인 (Bodock)'));
        await tester.pump();
        expect(manager.teacherLoginCalls, 0);

        // Complete lookup
        lookupCompleter.complete(const []);
        await tester.pumpAndSettle();

        // Now start Teacher Google Login and leave it pending
        await tester.tap(find.text('Google 계정으로 교사 로그인 (Bodock)'));
        await tester.pump();
        expect(manager.teacherLoginCalls, 1);

        // While OAuth is active, tapping 학교 조회 must be disabled (no extra call)
        final callsBefore = manager.lookupCalls;
        await tester.tap(find.text('학교 조회'));
        await tester.pump();
        expect(manager.lookupCalls, callsBefore);

        loginCompleter.complete(
          const BodockTeacherAuthResult(success: false, error: 'cancelled'),
        );
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '15. STEP 3 never labels raw search text as NEIS code',
      (tester) async {
        final manager = _ControllableOobeManager(
          lookupHandler: (_) async => const [],
          mockTeacherEmail: 'teacher@school.kr',
        );
        addTearDown(manager.dispose);
        await manager.saveOobeProfile(
          role: 'teacher',
          schoolId: 'zztest123',
          schoolName: '테스트학교',
          grade: 1,
          classNo: 1,
        );
        await pumpOobeStep2(tester, manager, presetId: 'teacher');

        // Clear search field and use teacher skip
        await tester.enterText(find.byType(TextField).at(0), '');
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('oobe-step2-next-btn')));
        await tester.tap(find.byKey(const Key('oobe-step2-next-btn')));
        await tester.pumpAndSettle();

        final skipBtn = find.byKey(const Key('oobe-step2-skip-school-btn'));
        await tester.ensureVisible(skipBtn);
        await tester.tap(skipBtn);
        await tester.pumpAndSettle();

        expect(find.textContaining('STEP 3 / 3'), findsOneWidget);
        expect(find.textContaining('NEIS 코드(zztest123)'), findsNothing);
      },
    );

    testWidgets(
      '16. Class OOBE STEP 2 renders cleanly with zero overflow at 320/360/390/1280px',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        for (final width in <double>[320, 360, 390, 1280]) {
          SharedPreferences.setMockInitialValues(<String, Object>{});
          tester.view.physicalSize = Size(width, 1000);
          final manager = BodockModuleManager();

          await tester.pumpWidget(
            MaterialApp(
              home: BodockOobeFallback(
                manager: manager,
                presetId: 'class',
                title: 'Bodock',
                onReady: () {},
                skipRemoteBootstrap: true,
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.ensureVisible(find.text('교실 모드로 계속'));
          await tester.tap(find.text('교실 모드로 계속'));
          await tester.pumpAndSettle();

          expect(find.textContaining('STEP 2 / 3'), findsOneWidget);
          expect(find.text('급식실 번호'), findsOneWidget);
          expect(
            tester.takeException(),
            isNull,
            reason: 'unexpected overflow in class STEP 2 at width $width',
          );

          await tester.pumpWidget(const SizedBox.shrink());
          manager.dispose();
        }
      },
    );
  });
}
