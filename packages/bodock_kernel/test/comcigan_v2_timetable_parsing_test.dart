import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _RoutingMockHttpClient extends http.BaseClient {
  _RoutingMockHttpClient(this._handler);

  final Future<http.Response> Function(http.BaseRequest request) _handler;
  final List<Uri> requestedUris = <Uri>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestedUris.add(request.url);
    final resp = await _handler(request);
    return http.StreamedResponse(
      Stream<List<int>>.value(resp.bodyBytes),
      resp.statusCode,
      headers: resp.headers,
      request: request,
    );
  }
}

http.Response _jsonResponse(Map<String, dynamic> body, {int statusCode = 200}) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    statusCode,
    headers: const <String, String>{
      'content-type': 'application/json; charset=utf-8',
    },
  );
}

Map<String, dynamic> _buildNeisTimetableResponse({
  required String endpoint,
  required String ymd,
  required String subject,
}) {
  return <String, dynamic>{
    endpoint: <dynamic>[
      <String, dynamic>{
        'head': <dynamic>[
          <String, dynamic>{'list_total_count': 1},
          <String, dynamic>{
            'RESULT': <String, dynamic>{
              'CODE': 'INFO-000',
              'MESSAGE': '정상 처리되었습니다.',
            },
          },
        ],
      },
      <String, dynamic>{
        'row': <dynamic>[
          <String, dynamic>{
            'ALL_TI_YMD': ymd,
            'PERIO': '1',
            'ITRT_CNTNT': subject,
            'CLRM_NM': '2-1',
          },
        ],
      },
    ],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Comcigan v2 timetable.{월~금} parsing and grade/class query', () {
    test(
      'parses comcigan-v2 timetable.{월~금}, filters empty placeholders, sorts by period, passes grade/class, and avoids NEIS fallback',
      () async {
        final mockClient = _RoutingMockHttpClient((request) async {
          final uri = request.url;
          if (uri.host == 'comcigan.753210.xyz' &&
              uri.path == '/api/comcigan/lookup') {
            return _jsonResponse(<String, dynamic>{
              'ok': true,
              'fallback': false,
              'source': 'comcigan-v2',
              'schoolCode': 45985,
              'grade': 2,
              'classNo': 1,
              'updatedAt': '2026-12-18 13:46:59',
              'timetable': <String, dynamic>{
                '월': <dynamic>[
                  <String, dynamic>{
                    'period': 3,
                    'subject': '수학',
                    'teacher': '이영*',
                    'teacherKey': '이영',
                  },
                  <String, dynamic>{'subject': '', 'teacher': ''},
                  <String, dynamic>{
                    'period': 1,
                    'subject': '도덕',
                    'teacher': '김수*',
                    'teacherKey': '김수',
                  },
                  <String, dynamic>{
                    'period': 2,
                    'subject': '   ',
                    'teacher': '공백*',
                  },
                ],
                '화': <dynamic>[
                  <String, dynamic>{
                    'period': 1,
                    'subject': '국어',
                    'teacher': '박민*',
                    'teacherKey': '박민',
                  },
                ],
                '수': <dynamic>[
                  <String, dynamic>{
                    'period': 2,
                    'subject': '영어',
                    'teacher': '최지*',
                    'teacherKey': '최지',
                  },
                  <String, dynamic>{
                    'period': 1,
                    'subject': '과학',
                    'teacher': '정하*',
                    'teacherKey': '정하',
                  },
                ],
                '목': <dynamic>[
                  <String, dynamic>{
                    'period': 1,
                    'subject': '역사',
                    'teacher': '강도*',
                    'teacherKey': '강도',
                  },
                ],
                '금': <dynamic>[
                  <String, dynamic>{'subject': '', 'teacher': ''},
                  <String, dynamic>{
                    'period': 4,
                    'subject': '체육',
                    'teacher': '윤서*',
                    'teacherKey': '윤서',
                  },
                ],
              },
            });
          }
          // Force direct Comcigan (comci.net) or any other upstream to fail so
          // the worker proxy path (used on web) is exercised.
          return http.Response('unavailable', 503);
        });

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        manager.configureComciganForTest(
          httpClient: mockClient,
          timeout: const Duration(milliseconds: 500),
        );

        final res = await http.runWithClient(
          () => manager.syscalls.ipcCall('sys-neis', 'getTimetable', <String, dynamic>{
            'comciganCode': 45985,
            'grade': 2,
            'classNo': 1,
            'weekday': 1,
            'offset': 0,
            'atptCode': 'J10',
            'sdSchulCode': '7530000',
          }),
          () => mockClient,
        ) as Map<String, dynamic>;

        // Verify worker request URL contains code, offset, grade, and class.
        final workerCalls = mockClient.requestedUris
            .where((u) =>
                u.host == 'comcigan.753210.xyz' &&
                u.path == '/api/comcigan/lookup')
            .toList();
        expect(workerCalls, hasLength(1));
        expect(workerCalls.first.queryParameters['code'], '45985');
        expect(workerCalls.first.queryParameters['offset'], '0');
        expect(workerCalls.first.queryParameters['grade'], '2');
        expect(workerCalls.first.queryParameters['class'], '1');

        // Verify NEIS was never called.
        final neisCalls = mockClient.requestedUris
            .where((u) => u.host.contains('neis.go.kr'))
            .toList();
        expect(neisCalls, isEmpty);

        // Verify origin and source.
        expect(res['origin'], 'comcigan');
        expect(res['source'], 'comcigan-worker');
        expect(res['grade'], 2);
        expect(res['classNo'], 1);

        // Verify Monday periods: sorted ascending, empty placeholders excluded,
        // normalized to {period, subject, teacher}.
        final periods = (res['periods'] as List).cast<Map<String, dynamic>>();
        expect(periods, <Map<String, dynamic>>[
          <String, dynamic>{'period': 1, 'subject': '도덕', 'teacher': '김수*'},
          <String, dynamic>{'period': 3, 'subject': '수학', 'teacher': '이영*'},
        ]);

        // Verify full 5-day mapping (월~금).
        final days = (res['days'] as List)
            .map((d) => (d as List).cast<Map<String, dynamic>>())
            .toList();
        expect(days, hasLength(5));
        expect(days[0], periods);
        expect(days[1], <Map<String, dynamic>>[
          <String, dynamic>{'period': 1, 'subject': '국어', 'teacher': '박민*'},
        ]);
        expect(days[2], <Map<String, dynamic>>[
          <String, dynamic>{'period': 1, 'subject': '과학', 'teacher': '정하*'},
          <String, dynamic>{'period': 2, 'subject': '영어', 'teacher': '최지*'},
        ]);
        expect(days[3], <Map<String, dynamic>>[
          <String, dynamic>{'period': 1, 'subject': '역사', 'teacher': '강도*'},
        ]);
        expect(days[4], <Map<String, dynamic>>[
          <String, dynamic>{'period': 4, 'subject': '체육', 'teacher': '윤서*'},
        ]);
      },
    );

    test('maps weekday 1..5 accurately to 월..금 and includes offset in lookup URL', () async {
      final mockClient = _RoutingMockHttpClient((request) async {
        final uri = request.url;
        if (uri.host == 'comcigan.753210.xyz' &&
            uri.path == '/api/comcigan/lookup') {
          return _jsonResponse(<String, dynamic>{
            'ok': true,
            'fallback': false,
            'source': 'comcigan-v2',
            'schoolCode': 45985,
            'grade': 3,
            'classNo': 4,
            'timetable': <String, dynamic>{
              '월': <dynamic>[
                <String, dynamic>{'period': 1, 'subject': '월과목', 'teacher': '월교사*'},
              ],
              '화': <dynamic>[
                <String, dynamic>{'period': 1, 'subject': '화과목', 'teacher': '화교사*'},
              ],
              '수': <dynamic>[
                <String, dynamic>{'period': 1, 'subject': '수과목', 'teacher': '수교사*'},
              ],
              '목': <dynamic>[
                <String, dynamic>{'period': 1, 'subject': '목과목', 'teacher': '목교사*'},
              ],
              '금': <dynamic>[
                <String, dynamic>{'period': 1, 'subject': '금과목', 'teacher': '금교사*'},
              ],
            },
          });
        }
        return http.Response('unavailable', 503);
      });

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      manager.configureComciganForTest(
        httpClient: mockClient,
        timeout: const Duration(milliseconds: 500),
      );

      const expectedSubjects = <String>['월과목', '화과목', '수과목', '목과목', '금과목'];
      for (var weekday = 1; weekday <= 5; weekday++) {
        final res = await http.runWithClient(
          () => manager.syscalls.ipcCall('sys-neis', 'getTimetable', <String, dynamic>{
            'comciganCode': 45985,
            'grade': 3,
            'classNo': 4,
            'weekday': weekday,
            'offset': 1,
          }),
          () => mockClient,
        ) as Map<String, dynamic>;

        expect(res['origin'], 'comcigan');
        expect(res['source'], 'comcigan-worker');
        final periods = (res['periods'] as List).cast<Map<String, dynamic>>();
        expect(periods, hasLength(1));
        expect(periods.first['subject'], expectedSubjects[weekday - 1]);
      }

      final workerCall = mockClient.requestedUris.firstWhere(
        (u) => u.host == 'comcigan.753210.xyz' && u.path == '/api/comcigan/lookup',
      );
      expect(workerCall.queryParameters['offset'], '1');
      expect(workerCall.queryParameters['grade'], '3');
      expect(workerCall.queryParameters['class'], '4');
    });

    test('falls back to NEIS when comcigan-v2 returns only empty placeholders', () async {
      final mockClient = _RoutingMockHttpClient((request) async {
        final uri = request.url;
        if (uri.host == 'comcigan.753210.xyz' &&
            uri.path == '/api/comcigan/lookup') {
          return _jsonResponse(<String, dynamic>{
            'ok': true,
            'fallback': false,
            'source': 'comcigan-v2',
            'schoolCode': 45985,
            'grade': 2,
            'classNo': 1,
            'timetable': <String, dynamic>{
              '월': <dynamic>[
                <String, dynamic>{'subject': '', 'teacher': ''},
              ],
              '화': <dynamic>[],
              '수': <dynamic>[],
              '목': <dynamic>[],
              '금': <dynamic>[],
            },
          });
        }
        if (uri.host == 'open.neis.go.kr' &&
            uri.path.endsWith('/hisTimetable')) {
          final fromYmd = uri.queryParameters['TI_FROM_YMD'] ?? '20261214';
          return _jsonResponse(
            _buildNeisTimetableResponse(
              endpoint: 'hisTimetable',
              ymd: fromYmd,
              subject: 'NEIS폴백국어',
            ),
          );
        }
        return http.Response('unavailable', 503);
      });

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      manager.configureComciganForTest(
        httpClient: mockClient,
        timeout: const Duration(milliseconds: 500),
      );

      final res = await http.runWithClient(
        () => manager.syscalls.ipcCall('sys-neis', 'getTimetable', <String, dynamic>{
          'comciganCode': 45985,
          'grade': 2,
          'classNo': 1,
          'weekday': 1,
          'offset': 0,
          'atptCode': 'J10',
          'sdSchulCode': '7530000',
        }),
        () => mockClient,
      ) as Map<String, dynamic>;

      expect(res['origin'], 'neis');
      final periods = (res['periods'] as List).cast<Map<String, dynamic>>();
      expect(periods, hasLength(1));
      expect(periods.first['subject'], 'NEIS폴백국어');
    });

    test('falls back to NEIS when comcigan worker returns HTTP 500 error', () async {
      final mockClient = _RoutingMockHttpClient((request) async {
        final uri = request.url;
        if (uri.host == 'comcigan.753210.xyz' &&
            uri.path == '/api/comcigan/lookup') {
          return http.Response('Internal Server Error', 500);
        }
        if (uri.host == 'open.neis.go.kr' &&
            uri.path.endsWith('/hisTimetable')) {
          final fromYmd = uri.queryParameters['TI_FROM_YMD'] ?? '20261214';
          return _jsonResponse(
            _buildNeisTimetableResponse(
              endpoint: 'hisTimetable',
              ymd: fromYmd,
              subject: 'NEIS오류폴백수학',
            ),
          );
        }
        return http.Response('unavailable', 503);
      });

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      manager.configureComciganForTest(
        httpClient: mockClient,
        timeout: const Duration(milliseconds: 500),
      );

      final res = await http.runWithClient(
        () => manager.syscalls.ipcCall('sys-neis', 'getTimetable', <String, dynamic>{
          'comciganCode': 45985,
          'grade': 2,
          'classNo': 1,
          'weekday': 1,
          'offset': 0,
          'atptCode': 'J10',
          'sdSchulCode': '7530000',
        }),
        () => mockClient,
      ) as Map<String, dynamic>;

      expect(res['origin'], 'neis');
      final periods = (res['periods'] as List).cast<Map<String, dynamic>>();
      expect(periods, hasLength(1));
      expect(periods.first['subject'], 'NEIS오류폴백수학');
    });

    test('preserves legacy __parsed__ and raw 자료492/자료446/자료147 parsing', () async {
      final rawMockClient = _RoutingMockHttpClient((request) async {
        final uri = request.url;
        if (uri.host == 'comcigan.753210.xyz' &&
            uri.path == '/api/comcigan/lookup') {
          return _jsonResponse(<String, dynamic>{
            '분리': 100,
            '자료492': <String>['', '물리'],
            '자료446': <String>['', '김교*'],
            '자료147': <dynamic>[
              <dynamic>[],
              <dynamic>[
                <dynamic>[],
                <dynamic>[
                  <dynamic>[],
                  <dynamic>[0, 101], // weekday 1, period 1 -> teacher 1, subject 1
                ],
              ],
            ],
          });
        }
        return http.Response('unavailable', 503);
      });

      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      manager.configureComciganForTest(
        httpClient: rawMockClient,
        timeout: const Duration(milliseconds: 500),
      );

      final res = await http.runWithClient(
        () => manager.syscalls.ipcCall('sys-neis', 'getTimetable', <String, dynamic>{
          'comciganCode': 45985,
          'grade': 1,
          'classNo': 1,
          'weekday': 1,
          'offset': 0,
        }),
        () => rawMockClient,
      ) as Map<String, dynamic>;

      expect(res['origin'], 'comcigan');
      expect(res['source'], 'comcigan-worker');
      final periods = (res['periods'] as List).cast<Map<String, dynamic>>();
      expect(periods, <Map<String, dynamic>>[
        <String, dynamic>{'period': 1, 'subject': '물리', 'teacher': '김교*'},
      ]);
    });
  });
}
