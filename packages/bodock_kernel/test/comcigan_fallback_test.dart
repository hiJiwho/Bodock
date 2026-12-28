import 'dart:async';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _ThrowingHttpClient extends http.BaseClient {
  _ThrowingHttpClient(this.error);
  final Object error;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    throw error;
  }
}

class _StaticResponseHttpClient extends http.BaseClient {
  _StaticResponseHttpClient({
    required this.statusCode,
    required this.body,
  });

  final int statusCode;
  final String body;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream<List<int>>.value(body.codeUnits),
      statusCode,
    );
  }
}

class _HangingHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    return Completer<http.StreamedResponse>().future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Teacher (length - 1) anonymous matching', () {
    test('toAnonymousTeacherKey produces exact (length - 1) keys and preserves wildcards', () {
      expect(BodockModuleManager.toAnonymousTeacherKey('김철수'), '김철');
      expect(BodockModuleManager.toAnonymousTeacherKey('홍길동'), '홍길');
      expect(BodockModuleManager.toAnonymousTeacherKey('남궁민수'), '남궁민');
      expect(BodockModuleManager.toAnonymousTeacherKey('이산'), '이');
      expect(BodockModuleManager.toAnonymousTeacherKey('김*'), '김');
      expect(BodockModuleManager.toAnonymousTeacherKey('김철*'), '김철');
      expect(BodockModuleManager.toAnonymousTeacherKey('남궁민*'), '남궁민');
      expect(BodockModuleManager.toAnonymousTeacherKey('김철수 선생님'), '김철');
      expect(BodockModuleManager.toAnonymousTeacherKey(''), '');
    });

    test('matchesAnonymousTeacherName matches (length - 1) and wildcards without false positives', () {
      // Exact (length - 1) matches
      expect(BodockModuleManager.matchesAnonymousTeacherName('김철', '김철수'), isTrue);
      expect(BodockModuleManager.matchesAnonymousTeacherName('김철*', '김철수'), isTrue);
      expect(BodockModuleManager.matchesAnonymousTeacherName('홍길', '홍길동'), isTrue);
      expect(BodockModuleManager.matchesAnonymousTeacherName('홍길*', '홍길동'), isTrue);
      expect(BodockModuleManager.matchesAnonymousTeacherName('남궁민', '남궁민수'), isTrue);
      expect(BodockModuleManager.matchesAnonymousTeacherName('남궁민*', '남궁민수'), isTrue);
      expect(BodockModuleManager.matchesAnonymousTeacherName('이', '이산'), isTrue);
      expect(BodockModuleManager.matchesAnonymousTeacherName('이*', '이산'), isTrue);

      // Wildcard forms
      expect(BodockModuleManager.matchesAnonymousTeacherName('김철수', '김*'), isTrue);
      expect(BodockModuleManager.matchesAnonymousTeacherName('김철*', '김*'), isTrue);
      expect(BodockModuleManager.matchesAnonymousTeacherName('김철수', '김철*'), isTrue);
      expect(BodockModuleManager.matchesAnonymousTeacherName('김*', '김철수'), isTrue);

      // No false positives
      expect(BodockModuleManager.matchesAnonymousTeacherName('김철호', '김철수'), isFalse);
      expect(BodockModuleManager.matchesAnonymousTeacherName('남궁영수', '남궁민수'), isFalse);
      expect(BodockModuleManager.matchesAnonymousTeacherName('김영*', '김철수'), isFalse);
      expect(BodockModuleManager.matchesAnonymousTeacherName('이', '이철수'), isFalse);
      expect(BodockModuleManager.matchesAnonymousTeacherName('박영희', '김철수'), isFalse);
    });
  });

  group('Zero-crash Comcigan fallback', () {
    test('fetchComciganByNeis returns structured empty fallback on SocketException', () async {
      final manager = BodockModuleManager();
      manager.configureComciganForTest(
        httpClient: _ThrowingHttpClient(const SocketException('Upstream unreachable')),
        timeout: const Duration(milliseconds: 200),
      );

      final res = await manager.fetchComciganByNeis(
        officeCode: 'B10',
        schoolCode: '7081508',
        grade: 2,
        classNo: 1,
      );

      expect(res, isNotNull);
      expect(res!['ok'], isTrue);
      expect(res['fallback'], isTrue);
      expect(res['degraded'], isTrue);
      expect(res['source'], 'comcigan-fallback');
      expect(res['periods'], isEmpty);
      expect(res['timetable'], isEmpty);
      expect(res['warning'], isA<String>());
    });

    test('fetchComciganBySchool returns structured fallback on HTTP 500 or corrupt HTML', () async {
      final manager = BodockModuleManager();
      manager.configureComciganForTest(
        httpClient: _StaticResponseHttpClient(
          statusCode: 500,
          body: '<html><body>500 Internal Server Error</body></html>',
        ),
        timeout: const Duration(milliseconds: 200),
      );

      final res500 = await manager.fetchComciganBySchool(
        region: '서울',
        schoolName: '양동중학교',
        grade: 2,
        classNo: 1,
      );
      expect(res500, isNotNull);
      expect(res500!['ok'], isTrue);
      expect(res500['fallback'], isTrue);
      expect(res500['degraded'], isTrue);
      expect(res500['periods'], isEmpty);

      manager.configureComciganForTest(
        httpClient: _StaticResponseHttpClient(
          statusCode: 200,
          body: '<<<CORRUPT_NON_JSON>>>',
        ),
        timeout: const Duration(milliseconds: 200),
      );

      final resCorrupt = await manager.fetchComciganBySchool(
        region: '서울',
        schoolName: '양동중학교',
        grade: 2,
        classNo: 1,
      );
      expect(resCorrupt, isNotNull);
      expect(resCorrupt!['ok'], isTrue);
      expect(resCorrupt['fallback'], isTrue);
      expect(resCorrupt['degraded'], isTrue);
      expect(resCorrupt['source'], 'comcigan-fallback');
    });

    test('fetchComciganByNeis enforces strict timeout and falls back to cached timetable', () async {
      final manager = BodockModuleManager();
      manager.configureComciganForTest(
        httpClient: _HangingHttpClient(),
        timeout: const Duration(milliseconds: 80),
        cachedTodayTimetable: <String, dynamic>{
          'periods': [
            {'period': 1, 'subject': '수학', 'teacher': '김철*'},
          ],
        },
      );

      final sw = Stopwatch()..start();
      final res = await manager.fetchComciganByNeis(
        officeCode: 'B10',
        schoolCode: '7081508',
        grade: 2,
        classNo: 1,
      );
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(1500));
      expect(res, isNotNull);
      expect(res!['ok'], isTrue);
      expect(res['fallback'], isTrue);
      expect(res['degraded'], isTrue);
      expect(res['source'], 'comcigan-cache-fallback');
      expect((res['periods'] as List).length, 1);
      expect((res['periods'] as List).first['subject'], '수학');
    });

    test('_DirectComciganClient fetchDirectComciganWithFallback handles corrupt enc5 and timeout gracefully', () async {
      final manager = BodockModuleManager();
      manager.configureComciganForTest(
        httpClient: _StaticResponseHttpClient(
          statusCode: 200,
          body: 'enc5:NOT_VALID_BASE64:!!!CORRUPT!!!:0',
        ),
        timeout: const Duration(milliseconds: 100),
      );

      final emptyFallback = await manager.fetchDirectComciganWithFallback(
        schoolCode: 36179,
        grade: 2,
        classNo: 1,
      );
      expect(emptyFallback['ok'], isTrue);
      expect(emptyFallback['fallback'], isTrue);
      expect(emptyFallback['degraded'], isTrue);
      expect(emptyFallback['source'], 'comcigan-fallback');
      expect(emptyFallback['periods'], isEmpty);

      manager.configureComciganForTest(
        httpClient: _HangingHttpClient(),
        timeout: const Duration(milliseconds: 60),
      );
      final cachedFallback = await manager.fetchDirectComciganWithFallback(
        schoolCode: 36179,
        grade: 2,
        classNo: 1,
        cachedFallback: <String, dynamic>{
          'periods': [
            {'period': 2, 'subject': '과학', 'teacher': '남궁민*'},
          ],
        },
      );
      expect(cachedFallback['ok'], isTrue);
      expect(cachedFallback['fallback'], isTrue);
      expect(cachedFallback['source'], 'comcigan-cache-fallback');
      expect((cachedFallback['periods'] as List).first['teacher'], '남궁민*');
    });

    test('fetchTeacherTimetable never throws on upstream failure and preserves anonymousMatchKey', () async {
      final manager = BodockModuleManager();
      manager.configureComciganForTest(
        httpClient: _ThrowingHttpClient(const SocketException('Connection refused')),
        timeout: const Duration(milliseconds: 100),
      );

      final res = await manager.fetchTeacherTimetable(teacherNameOverride: '남궁민수');
      expect(res['ok'], isTrue);
      expect(res['fallback'], isTrue);
      expect(res['degraded'], isTrue);
      expect(res['source'], 'comcigan-fallback');
      expect(res['anonymousMatchKey'], '남궁민');
      expect(res['todayPeriods'], isEmpty);
    });

    test('W2: HTTP 404 HTML sets comciganProxyStatus=http_404 and skips JSON parse', () async {
      final html404 = http.Response(
        '<!DOCTYPE html><html><head><title>Page not found</title></head><body>Page not found</body></html>',
        404,
        headers: const <String, String>{'content-type': 'text/html; charset=utf-8'},
      );
      expect(BodockModuleManager.isComciganJsonResponse(html404), isFalse);
      expect(
        BodockModuleManager.isComciganJsonResponse(
          http.Response(
            '<html><body>200 HTML</body></html>',
            200,
            headers: const <String, String>{'content-type': 'text/html'},
          ),
        ),
        isFalse,
      );
      expect(
        BodockModuleManager.isComciganJsonResponse(
          http.Response(
            '{"ok":true}',
            200,
            headers: const <String, String>{'content-type': 'application/json'},
          ),
        ),
        isTrue,
      );

      final manager = BodockModuleManager();
      manager.configureComciganForTest(
        httpClient: _StaticResponseHttpClient(
          statusCode: 404,
          body: '<!DOCTYPE html><html><body>Page not found</body></html>',
        ),
        timeout: const Duration(milliseconds: 200),
      );

      final res = await manager.fetchComciganByNeis(
        officeCode: 'B10',
        schoolCode: '7081508',
        grade: 1,
        classNo: 1,
      );
      expect(res, isNotNull);
      expect(res!['fallback'], isTrue);
      expect(manager.comciganProxyStatus, 'http_404');
      expect(manager.comciganProxyLastHttpStatus, 404);
      expect(manager.isComciganProxyDegraded, isTrue);
    });
  });
}
