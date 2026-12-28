import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _MockNeisHttpClient extends http.BaseClient {
  _MockNeisHttpClient(this.handler);
  final http.Response Function(Uri uri) handler;
  final List<Uri> requestedUris = <Uri>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestedUris.add(request.url);
    final resp = handler(request.url);
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(resp.body)),
      resp.statusCode,
      headers: resp.headers,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('W3: _resolveNeisSchoolCodes numeric SD_SCHUL_CODE fallback', () {
    test('falls back to SD_SCHUL_CODE when SCHUL_NM is a dummy name (INFO-200)', () async {
      final mockClient = _MockNeisHttpClient((uri) {
        if (uri.queryParameters['SCHUL_NM'] == 'Bo-dock 스마트 스쿨') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'RESULT': <String, dynamic>{
                'CODE': 'INFO-200',
                'MESSAGE': '해당하는 데이터가 없습니다.',
              },
            }),
            200,
            headers: const <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (uri.queryParameters['SD_SCHUL_CODE'] == '7081508') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'schoolInfo': <dynamic>[
                <String, dynamic>{'head': const <dynamic>[]},
                <String, dynamic>{
                  'row': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'ATPT_OFCDC_SC_CODE': 'B10',
                      'SD_SCHUL_CODE': '7081508',
                      'SCHUL_NM': '양동중학교',
                      'SCHUL_KND_SC_NM': '중학교',
                    },
                  ],
                },
              ],
            }),
            200,
            headers: const <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 404);
      });

      final manager = BodockModuleManager();
      manager.neisHttpClientOverride = mockClient;
      await manager.saveOobeProfile(
        role: 'teacher',
        schoolId: '7081508',
        schoolName: 'Bo-dock 스마트 스쿨',
        grade: 1,
        classNo: 1,
      );

      final resolved = await manager.resolveNeisSchoolCodesForTest('Bo-dock 스마트 스쿨');

      expect(resolved, isNotNull);
      expect(resolved!.$1, 'B10');
      expect(resolved.$2, '7081508');
      expect(resolved.$3, '중학교');
      expect(manager.atptCode, 'B10');
      expect(manager.sdSchulCode, '7081508');
      expect(manager.schoolKind, '중학교');
      expect(
        mockClient.requestedUris.any((u) => u.queryParameters['SCHUL_NM'] == 'Bo-dock 스마트 스쿨'),
        isTrue,
      );
      expect(
        mockClient.requestedUris.any((u) => u.queryParameters['SD_SCHUL_CODE'] == '7081508'),
        isTrue,
      );
    });

    test('resolves directly via SD_SCHUL_CODE when schoolName is empty', () async {
      final mockClient = _MockNeisHttpClient((uri) {
        if (uri.queryParameters['SD_SCHUL_CODE'] == '7010083') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'schoolInfo': <dynamic>[
                <String, dynamic>{'head': const <dynamic>[]},
                <String, dynamic>{
                  'row': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'ATPT_OFCDC_SC_CODE': 'B10',
                      'SD_SCHUL_CODE': '7010083',
                      'SCHUL_NM': '서울고등학교',
                      'SCHUL_KND_SC_NM': '고등학교',
                    },
                  ],
                },
              ],
            }),
            200,
            headers: const <String, String>{'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 404);
      });

      final manager = BodockModuleManager();
      manager.neisHttpClientOverride = mockClient;
      await manager.saveOobeProfile(
        role: 'teacher',
        schoolId: '7010083',
        schoolName: '',
        grade: 1,
        classNo: 1,
      );

      final resolved = await manager.resolveNeisSchoolCodesForTest('');
      expect(resolved, ('B10', '7010083', '고등학교'));
      expect(mockClient.requestedUris.length, 1);
      expect(mockClient.requestedUris.first.queryParameters['SD_SCHUL_CODE'], '7010083');
    });
  });
}
