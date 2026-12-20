import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('RTDB authenticated write token attachment (9-2)', () {
    Future<
        ({
          BodockModuleManager manager,
          List<({String method, Uri uri, String body})> requests,
        })> createManagerWithMockHttp({
      String? initialIdToken,
    }) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final tmpDir =
          await Directory.systemTemp.createTemp('bodock_rtdb_auth_write_');
      final evc = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
      addTearDown(() async {
        await evc.bridge.dispose();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final requests = <({String method, Uri uri, String body})>[];
      final mockClient = MockClient((request) async {
        requests.add((
          method: request.method,
          uri: request.url,
          body: request.body,
        ));
        return http.Response('{}', 200);
      });

      final manager = BodockModuleManager()
        ..attachEvcRuntime(evc)
        ..configureClassroomAlertHttpClientForTest(mockClient);
      manager.syscalls.httpClientOverride = mockClient;
      await manager.initialize();
      await manager.saveOobeProfile(
        role: 'class',
        schoolName: '양동중학교',
        schoolId: '7081508',
        grade: 1,
        classNo: 2,
      );
      if (initialIdToken != null) {
        manager.setClassroomAuthIdToken(initialIdToken);
      }
      addTearDown(manager.dispose);

      return (manager: manager, requests: requests);
    }

    test(
      'sys-rtdb sendMealCall, cancelMealCall, sendClassMessage, updateClassMessagePin, deleteClassMessage attach ?auth=<idToken>',
      () async {
        final ctx = await createManagerWithMockHttp(
          initialIdToken: 'fb_id_tok_teacher_01',
        );
        final m = ctx.manager;

        // 1. sendMealCall -> eat_calls/{school}_{g}_{c}.json?auth=...
        await m.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
          'schoolCode': '7081508',
          'grade': 1,
          'classNum': 2,
          'mealMessage': '급식실로 이동하세요!',
        });
        expect(ctx.requests, hasLength(1));
        expect(ctx.requests.last.method, 'PATCH');
        expect(ctx.requests.last.uri.path, '/eat_calls/7081508_1_2.json');
        expect(
          ctx.requests.last.uri.queryParameters['auth'],
          'fb_id_tok_teacher_01',
        );

        // 2. sendMealCall (ALL) -> meal_calls/{school}/latest.json?auth=...
        await m.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
          'schoolCode': '7081508',
          'targetClass': 'ALL',
          'mealMessage': '전교생 급식 호출',
        });
        expect(ctx.requests.last.method, 'PATCH');
        expect(ctx.requests.last.uri.path, '/meal_calls/7081508/latest.json');
        expect(
          ctx.requests.last.uri.queryParameters['auth'],
          'fb_id_tok_teacher_01',
        );

        // 3. cancelMealCall -> eat_calls/{school}_{g}_{c}.json?auth=...
        await m.syscalls.ipcCall('sys-rtdb', 'cancelMealCall', {
          'schoolCode': '7081508',
          'grade': 1,
          'classNum': 2,
        });
        expect(ctx.requests.last.method, 'PATCH');
        expect(ctx.requests.last.uri.path, '/eat_calls/7081508_1_2.json');
        expect(
          ctx.requests.last.uri.queryParameters['auth'],
          'fb_id_tok_teacher_01',
        );

        // 4. sendClassMessage -> messages/{school}/{class}/latest.json?auth=...
        await m.syscalls.ipcCall('sys-rtdb', 'sendClassMessage', {
          'schoolCode': '7081508',
          'targetClass': '1-2',
          'text': '4교시 체육관 집합',
          'sender': '김교사',
        });
        expect(ctx.requests.last.method, 'PUT');
        expect(ctx.requests.last.uri.path, '/messages/7081508/1-2/latest.json');
        expect(
          ctx.requests.last.uri.queryParameters['auth'],
          'fb_id_tok_teacher_01',
        );

        // 5. updateClassMessagePin -> PATCH messages/.../latest.json?auth=...
        await m.syscalls.ipcCall('sys-rtdb', 'updateClassMessagePin', {
          'schoolCode': '7081508',
          'targetClass': '1-2',
          'pinned': true,
        });
        expect(ctx.requests.last.method, 'PATCH');
        expect(ctx.requests.last.uri.path, '/messages/7081508/1-2/latest.json');
        expect(
          ctx.requests.last.uri.queryParameters['auth'],
          'fb_id_tok_teacher_01',
        );

        // 6. deleteClassMessage -> DELETE messages/.../latest.json?auth=...
        await m.syscalls.ipcCall('sys-rtdb', 'deleteClassMessage', {
          'schoolCode': '7081508',
          'targetClass': '1-2',
        });
        expect(ctx.requests.last.method, 'DELETE');
        expect(ctx.requests.last.uri.path, '/messages/7081508/1-2/latest.json');
        expect(
          ctx.requests.last.uri.queryParameters['auth'],
          'fb_id_tok_teacher_01',
        );

        // 7. Explicit per-call idToken overrides manager token
        await m.syscalls.ipcCall('sys-rtdb', 'sendClassMessage', {
          'schoolCode': '7081508',
          'targetClass': 'ALL',
          'text': '긴급 안내',
          'idToken': 'override_tok_99',
        });
        expect(ctx.requests.last.uri.path, '/messages/7081508/ALL/latest.json');
        expect(
          ctx.requests.last.uri.queryParameters['auth'],
          'override_tok_99',
        );
      },
    );

    test(
      'respondToClassroomAlert attaches ?auth=<idToken> to eat_calls PATCH when token is set and omits when unset',
      () async {
        final ctx = await createManagerWithMockHttp(
          initialIdToken: 'fb_classroom_tok_42',
        );
        final m = ctx.manager;

        final alert = BodockClassroomAlert(
          id: 'meal_7081508_1_2_100',
          type: 'meal_call',
          title: '급식 호출',
          body: '급식실로 오세요',
          from: '급식실',
          docId: '7081508_1_2',
          sentAtMs: DateTime.now().millisecondsSinceEpoch,
        );

        await m.respondToClassroomAlert(alert, response: 'confirmed');
        expect(ctx.requests, hasLength(1));
        expect(ctx.requests.first.method, 'PATCH');
        expect(ctx.requests.first.uri.path, '/eat_calls/7081508_1_2.json');
        expect(
          ctx.requests.first.uri.queryParameters['auth'],
          'fb_classroom_tok_42',
        );

        // Clear token -> no auth query parameter (backward compatibility)
        m.setClassroomAuthIdToken(null);
        await m.respondToClassroomAlert(alert, response: 'confirmed');
        expect(ctx.requests, hasLength(2));
        expect(ctx.requests.last.uri.queryParameters.containsKey('auth'), isFalse);
      },
    );

    test(
      'ensureClassroomAuthIdToken signs in via BodockClassroomIdentityService and enables authenticated RTDB writes',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final tmpDir =
            await Directory.systemTemp.createTemp('bodock_ensure_auth_tok_');
        final evc = BodockEvcRuntime(
          abStore: BodockAbSlotStore(tmpDir),
          bridge: BodockRootBridge(),
        );
        addTearDown(() async {
          await evc.bridge.dispose();
          if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
        });

        final seenUris = <Uri>[];
        final mockClient = MockClient((request) async {
          seenUris.add(request.url);
          if (request.url.host == 'identitytoolkit.googleapis.com') {
            return http.Response(
              jsonEncode({
                'localId': 'uid_cls_1_2',
                'idToken': 'minted_cls_id_tok_77',
                'refreshToken': 'ref_tok',
                'email': '102@7081508.bodock.local',
                'expiresIn': '3600',
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        });

        final manager = BodockModuleManager()
          ..attachEvcRuntime(evc)
          ..configureClassroomAlertHttpClientForTest(mockClient);
        manager.syscalls.httpClientOverride = mockClient;
        await manager.initialize();
        await manager.saveOobeProfile(
          role: 'class',
          schoolName: '양동중학교',
          schoolId: '7081508',
          grade: 1,
          classNo: 2,
        );
        addTearDown(manager.dispose);

        final acquired = await manager.ensureClassroomAuthIdToken(
          firebaseApiKey: 'test_firebase_api_key',
        );
        expect(acquired, 'minted_cls_id_tok_77');
        expect(manager.classroomAuthIdToken, 'minted_cls_id_tok_77');

        await manager.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
          'schoolCode': '7081508',
          'grade': 1,
          'classNum': 2,
        });
        expect(seenUris.last.path, '/eat_calls/7081508_1_2.json');
        expect(seenUris.last.queryParameters['auth'], 'minted_cls_id_tok_77');
      },
    );
  });
}
