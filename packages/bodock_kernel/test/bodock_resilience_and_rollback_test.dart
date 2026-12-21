import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('N-4 BodockErrorSanitizer', () {
    test('masks query secrets, bearer tokens, JSON secrets, and emails', () {
      const raw =
          'GET https://db.example.com/a.json?auth=eyJhbGciOi&key=AIzaSy12345 '
          'Authorization: Bearer secret_token_abc '
          '{"idToken":"tok_123","refreshToken":"ref_456"} '
          'user=teacher.kim@school.kr';
      final sanitized = BodockErrorSanitizer.sanitize(raw);
      expect(sanitized, isNot(contains('eyJhbGciOi')));
      expect(sanitized, isNot(contains('AIzaSy12345')));
      expect(sanitized, isNot(contains('secret_token_abc')));
      expect(sanitized, isNot(contains('tok_123')));
      expect(sanitized, isNot(contains('ref_456')));
      expect(sanitized, isNot(contains('teacher.kim@school.kr')));
      expect(sanitized, contains('***'));
      expect(sanitized, contains('<email>'));
    });

    test('preserves normal non-sensitive error text', () {
      const msg = 'SocketException: Failed host lookup';
      expect(BodockErrorSanitizer.sanitize(msg), msg);
    });
  });

  group('N-4 Corrupt JSON recovery', () {
    test('BodockModuleManifest.decodeList skips corrupt entries and malformed JSON',
        () {
      expect(BodockModuleManifest.decodeList('{not-valid-json'), isEmpty);
      expect(BodockModuleManifest.decodeList('{"not":"a-list"}'), isEmpty);

      final mixed = jsonEncode([
        'corrupt-string',
        123,
        {
          'id': 'mod-clock',
          'name': '시계',
          'version': '1.0.0',
          'entry': 'index.html',
        },
      ]);
      final decoded = BodockModuleManifest.decodeList(mixed);
      expect(decoded.length, 1);
      expect(decoded.first.id, 'mod-clock');
    });

    test('BodockPenStroke.fromJson ignores malformed points safely', () {
      final stroke = BodockPenStroke.fromJson({
        'id': 's1',
        'p': [
          [1.0, 2.0],
          'bad-point',
          [1.0],
          42,
        ],
      });
      expect(stroke.points.length, 1);
      expect(stroke.points.first.dx, 1.0);
    });
  });

  group('N-1 TeacherParityService offline pending queue', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('queues failed offline timetable upsert and preserves it across fetchRemote',
        () async {
      final failingClient = MockClient((req) async {
        return http.Response('offline', 503);
      });

      const adj = BodockTimetableAdjustment(
        id: '2_3_0_1',
        grade: 2,
        classNo: 3,
        weekdayIndex: 0,
        period: 1,
        subject: '수학',
        teacher: '김교사',
      );

      await BodockTimetableAdjustmentService.upsertAdjustment(
        adj,
        schoolCode: 'school1',
        idToken: 'tok',
        httpClient: failingClient,
      );
      expect(await BodockTimetableAdjustmentService.pendingCount(), 1);

      // Remote returns empty while flush still fails -> local pending edit must survive!
      final partialClient = MockClient((req) async {
        if (req.method == 'PUT') return http.Response('err', 503);
        return http.Response('null', 200);
      });
      final merged = await BodockTimetableAdjustmentService.fetchRemote(
        schoolCode: 'school1',
        grade: 2,
        classNo: 3,
        idToken: 'tok',
        httpClient: partialClient,
      );
      expect(merged.length, 1);
      expect(merged.first.subject, '수학');
      expect(await BodockTimetableAdjustmentService.pendingCount(), 1);

      // Now reconnect succeeds -> pending queue flushes to 0.
      var putSeen = false;
      final onlineClient = MockClient((req) async {
        if (req.method == 'PUT') {
          putSeen = true;
          return http.Response('{}', 200);
        }
        return http.Response(jsonEncode({'2_3_0_1': adj.toJson()}), 200);
      });
      final synced = await BodockTimetableAdjustmentService.fetchRemote(
        schoolCode: 'school1',
        grade: 2,
        classNo: 3,
        idToken: 'tok',
        httpClient: onlineClient,
      );
      expect(putSeen, isTrue);
      expect(await BodockTimetableAdjustmentService.pendingCount(), 0);
      expect(synced.length, 1);
    });

    test('queues failed offline special-room reservation and flushes on reconnect',
        () async {
      final failingClient = MockClient((req) async => http.Response('err', 503));
      const res = BodockSpecialRoomReservation(
        id: 'res_1',
        roomId: 'room_sci',
        roomName: '과학실',
        date: '2026-12-21',
        period: 2,
        grade: 2,
        classNo: 3,
        subject: '과학',
        teacherName: '이교사',
      );
      await BodockSpecialRoomService.addReservation(
        res,
        schoolCode: 'school1',
        idToken: 'tok',
        httpClient: failingClient,
      );
      expect(await BodockSpecialRoomService.pendingReservationCount(), 1);

      final onlineClient = MockClient((req) async {
        if (req.method == 'PUT') return http.Response('{}', 200);
        return http.Response(jsonEncode({'res_1': res.toJson()}), 200);
      });
      final list = await BodockSpecialRoomService.fetchReservationsRemote(
        schoolCode: 'school1',
        roomId: 'room_sci',
        idToken: 'tok',
        httpClient: onlineClient,
      );
      expect(await BodockSpecialRoomService.pendingReservationCount(), 0);
      expect(list.length, 1);
      expect(list.first.id, 'res_1');
    });
  });

  group('N-2 BodockClassroomIdentityService terminal auth errors', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('flags USER_DISABLED as non-retryable and skips signUp fallback',
        () async {
      var requestCount = 0;
      final client = MockClient((req) async {
        requestCount++;
        return http.Response(
          jsonEncode({
            'error': {'code': 400, 'message': 'USER_DISABLED'},
          }),
          400,
        );
      });
      final svc = BodockClassroomIdentityService(client: client);
      const identity = BodockClassroomIdentity(
        schoolId: 'test_school',
        grade: 2,
        classNum: 3,
      );
      final session = await svc.signInOrSignUp(
        identity,
        firebaseApiKey: 'AIzaSyFakeKeyForTest',
      );
      expect(session, isNull);
      expect(requestCount, 1);
      expect(svc.lastAuthErrorCode, 'USER_DISABLED');
      expect(svc.isNonRetryableAuthFailure, isTrue);
    });
  });

  group('N-3 BodockAbSlotStore integrity, rollback & removal', () {
    test('rejects checksum mismatch and cleans up on removeModule', () async {
      final tempDir = await Directory.systemTemp.createTemp('bodock_ab_test_');
      try {
        final store = BodockAbSlotStore(tempDir);
        await store.init();
        final v1Bytes = Uint8List.fromList(utf8.encode('module-v1-bytecode'));
        final v1Sha = BodockModuleCrypto.sha256Hex(v1Bytes);

        final ok1 = await store.silentAbUpdate(
          moduleId: 'mod-sample',
          tier: 'widget',
          version: '1.0.0',
          encryptedBytes: v1Bytes,
          expectedSha256: v1Sha,
        );
        expect(ok1, isTrue);
        expect(store.getRecord('mod-sample')?.activeVersion, '1.0.0');

        // Corrupt v2 with wrong checksum must throw without displacing v1.
        final badV2 = Uint8List.fromList(utf8.encode('corrupt-v2'));
        await expectLater(
          store.silentAbUpdate(
            moduleId: 'mod-sample',
            tier: 'widget',
            version: '2.0.0',
            encryptedBytes: badV2,
            expectedSha256: '0000deadbeef',
          ),
          throwsFormatException,
        );
        expect(store.getRecord('mod-sample')?.activeVersion, '1.0.0');

        await store.removeModule('mod-sample');
        expect(store.getRecord('mod-sample'), isNull);
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
