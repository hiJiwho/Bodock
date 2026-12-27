import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter/material.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// BDK-R57C: compiles a `.sys.BDM` bytecode module for the test A/B slot store
/// (same pattern as `bodock_4tier_runtime_test.dart`).
Uint8List _compileSysBdm({
  required String moduleId,
  required String source,
}) {
  final pkg = moduleId.replaceAll('-', '_');
  final compiler = Compiler()
    ..addPlugin(flutterEvalPlugin)
    ..addPlugin(const BodockEvalPlugin.compileOnly());
  final program = compiler.compile({
    pkg: {'main.dart': source},
  });
  return BodockModuleCrypto.encrypt(
    plaintext: program.write().buffer.asUint8List(),
    moduleId: moduleId,
  );
}

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var depth = 0; depth < 6; depth++) {
    if (Directory('${dir.path}/.github/workflows').existsSync() &&
        File('${dir.path}/database.rules.json').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  fail('Could not locate repository root from ${Directory.current.path}');
}

/// Mirrors the published store `cloud-core.sys.BDM` v2.0.0 (sha256 c02af2db…):
/// an `async` `handleIpc` that answers EVERY method with the generic echo
/// envelope `{"ok":true,"module":"cloud-core","method":"<method>"}`.
const String _storeCloudCoreStubSource = '''
Future<String> getVersion() async => '2.0.0';
Future<void> onBoot() async {}
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"ok":true,"module":"cloud-core","method":"' + method + '"}';
}
''';

class _R57cCtx {
  _R57cCtx({
    required this.manager,
    required this.evc,
    required this.tmpDir,
    required this.rtdbRequests,
    required this.identityRequests,
  });

  final BodockModuleManager manager;
  final BodockEvcRuntime evc;
  final Directory tmpDir;
  final List<http.Request> rtdbRequests;
  final List<http.Request> identityRequests;
}

/// Sets the R57c `@visibleForTesting` Firebase API key override when present.
/// On the pre-R57c baseline (BEFORE reproduction) the field does not exist, so
/// the dynamic setter throws and the compile-time `--dart-define` value is used.
void _setClassroomAuthApiKeyOverride(
  BodockModuleManager manager,
  String key,
) {
  try {
    // ignore: avoid_dynamic_calls
    (manager as dynamic).classroomAuthFirebaseApiKeyOverride = key;
  } on NoSuchMethodError {
    // Pre-R57c baseline: no test seam available.
  }
}

/// Builds a teacher-role manager with the store `cloud-core.sys.BDM` echo stub
/// installed in the EVC A/B slot store, plus a MockClient that accepts ONLY
/// `?auth=tok_hidden_101` for RTDB writes (HTTP 401 otherwise).
Future<_R57cCtx> _createTeacherStubCtx({
  required bool installCloudCoreStub,
  String? initialToken,
  bool identityFailsWithOperationNotAllowed = false,
  String? apiKeyOverride,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final tmpDir = await Directory.systemTemp.createTemp('bodock_r57c_teacher_');
  final abStore = BodockAbSlotStore(tmpDir);
  await abStore.init();
  final bridge = BodockRootBridge();
  await bridge.init();
  final evc = BodockEvcRuntime(abStore: abStore, bridge: bridge);

  if (installCloudCoreStub) {
    final stub = _compileSysBdm(
      moduleId: 'cloud-core',
      source: _storeCloudCoreStubSource,
    );
    await abStore.silentAbUpdate(
      moduleId: 'cloud-core',
      tier: 'system',
      version: '2.0.0',
      encryptedBytes: stub,
    );
  }

  final rtdbRequests = <http.Request>[];
  final identityRequests = <http.Request>[];
  final mockClient = MockClient((req) async {
    if (req.url.host == 'identitytoolkit.googleapis.com') {
      identityRequests.add(req);
      if (identityFailsWithOperationNotAllowed) {
        return http.Response(
          jsonEncode({
            'error': {'message': 'OPERATION_NOT_ALLOWED'},
          }),
          400,
        );
      }
      return http.Response(
        jsonEncode({
          'localId': 'uid_hidden_101',
          'idToken': 'tok_hidden_101',
          'refreshToken': 'rt_hidden_101',
          'expiresIn': '3600',
        }),
        200,
      );
    }
    if (req.url.host.endsWith('firebaseio.com')) {
      rtdbRequests.add(req);
      final auth = req.url.queryParameters['auth'];
      if (auth != 'tok_hidden_101') {
        return http.Response('{"error":"Permission denied"}', 401);
      }
      return http.Response('{}', 200);
    }
    return http.Response('{}', 200);
  });

  final manager = BodockModuleManager()
    ..attachEvcRuntime(evc)
    ..configureClassroomAlertHttpClientForTest(mockClient);
  manager.syscalls.httpClientOverride = mockClient;
  if (apiKeyOverride != null) {
    _setClassroomAuthApiKeyOverride(manager, apiKeyOverride);
  }
  await manager.saveOobeProfile(
    role: 'teacher',
    schoolName: 'test-school',
    schoolId: 'test-school',
    grade: 1,
    classNo: 1,
    teacherName: 'project 2024',
  );
  if (initialToken != null) {
    manager.setClassroomAuthIdToken(
      initialToken,
      session: BodockClassroomAuthSession(
        uid: 'uid_hidden_101',
        idToken: initialToken,
        refreshToken: 'rt_hidden_101',
        email: '',
        expiresAtMs:
            DateTime.now().millisecondsSinceEpoch + const Duration(hours: 1).inMilliseconds,
      ),
    );
  }

  return _R57cCtx(
    manager: manager,
    evc: evc,
    tmpDir: tmpDir,
    rtdbRequests: rtdbRequests,
    identityRequests: identityRequests,
  );
}

Future<void> _disposeCtx(_R57cCtx ctx) async {
  ctx.manager.dispose();
  await ctx.evc.bridge.dispose();
  if (await ctx.tmpDir.exists()) {
    await ctx.tmpDir.delete(recursive: true);
  }
}

void main() {
  const mealCallManifest = BodockModuleManifest(
    id: 'meal-call',
    name: 'MealCallDock',
    version: '2.0.0',
    layer: BodockLayer.firstmod,
    entry: 'logic.dart',
  );
  const msgDockManifest = BodockModuleManifest(
    id: 'class-msg',
    name: 'MsgDock',
    version: '2.0.0',
    layer: BodockLayer.firstmod,
    entry: 'logic.dart',
  );

  group('BDK-R57C-01/02: store cloud-core.sys.BDM echo stub must not hijack sys-rtdb', () {
    test(
        'teacher MsgDock sendClassMessage falls back to built-in sys-rtdb and writes messages/test-school/1-1/latest with ?auth=',
        () async {
      final ctx = await _createTeacherStubCtx(
        installCloudCoreStub: true,
        apiKeyOverride: 'test_r57c_firebase_key',
      );
      addTearDown(() => _disposeCtx(ctx));

      final res = await ctx.manager.syscalls.ipcCall(
        'sys-rtdb',
        'sendClassMessage',
        <String, dynamic>{
          'id': 'msg-r57c-1',
          'messageId': 'msg-r57c-1',
          'schoolCode': 'test-school',
          'targetClass': '1-1',
          'text': 'TC-07 classroom message test',
          'message': 'TC-07 classroom message test',
          'body': 'TC-07 classroom message test',
          'sender': 'project 2024',
          'from': 'project 2024',
          'priority': '일반',
          'urgent': false,
          'pinned': false,
        },
      );

      expect(
        res,
        isA<Map>(),
        reason: 'store cloud-core echo stub must fall back to built-in sys-rtdb',
      );
      expect((res as Map)['ok'], isTrue);
      expect(res['status'], 200);

      final puts = ctx.rtdbRequests
          .where((r) => r.method == 'PUT' && r.url.path.contains('/messages/'))
          .toList();
      expect(puts, hasLength(1));
      expect(puts.single.url.path, '/messages/test-school/1-1/latest.json');
      expect(puts.single.url.queryParameters['auth'], 'tok_hidden_101');
      final body = jsonDecode(puts.single.body) as Map<String, dynamic>;
      expect(body['schoolCode'], 'test-school');
      expect(body['classId'], '1-1');
      expect(body['text'], 'TC-07 classroom message test');
      expect(body['sentAt'], isA<int>());
    });

    test(
        'teacher MealCallDock sendMealCall falls back to built-in sys-rtdb and patches eat_calls/test-school_1_1 with called/callId/mealMessage',
        () async {
      final ctx = await _createTeacherStubCtx(
        installCloudCoreStub: true,
        apiKeyOverride: 'test_r57c_firebase_key',
      );
      addTearDown(() => _disposeCtx(ctx));

      final res = await ctx.manager.syscalls.ipcCall(
        'sys-rtdb',
        'sendMealCall',
        <String, dynamic>{
          'schoolCode': 'test-school',
          'schoolId': 'test-school',
          'grade': 1,
          'classNum': 1,
          'classNo': 1,
          'mealMessage': '급식실로 이동해 주세요!',
          'message': '급식실로 이동해 주세요!',
          'sender': 'project 2024',
        },
      );

      expect(res, isA<Map>());
      expect((res as Map)['ok'], isTrue);
      expect(res['status'], 200);

      final patches = ctx.rtdbRequests
          .where((r) =>
              r.method == 'PATCH' && r.url.path.contains('/eat_calls/'))
          .toList();
      expect(patches, hasLength(1));
      expect(patches.single.url.path, '/eat_calls/test-school_1_1.json');
      expect(patches.single.url.queryParameters['auth'], 'tok_hidden_101');
      final body = jsonDecode(patches.single.body) as Map<String, dynamic>;
      expect(body['called'], isTrue);
      expect(body['schoolCode'], 'test-school');
      expect(body['callId'], isA<String>());
      expect(body['calledAt'], isA<int>());
      expect(body['mealMessage'], '급식실로 이동해 주세요!');
    });

    test(
        'bridge-registered echo stub carrying the store "module" key also falls back to built-in sys-rtdb',
        () async {
      final ctx = await _createTeacherStubCtx(
        installCloudCoreStub: false,
        initialToken: 'tok_hidden_101',
      );
      addTearDown(() => _disposeCtx(ctx));

      ctx.evc.bridge.registerIpc(
        'sys-rtdb.set',
        (_) => jsonEncode(<String, dynamic>{
          'ok': true,
          'module': 'cloud-core',
          'method': 'set',
        }),
      );

      final res = await ctx.manager.syscalls.ipcCall(
        'sys-rtdb',
        'set',
        <String, dynamic>{
          'path': 'messages/test-school/1-1/latest',
          'value': <String, dynamic>{
            'schoolCode': 'test-school',
            'classId': '1-1',
            'text': 'bridge stub fallback',
            'sentAt': 1,
          },
        },
      );
      expect(res, isA<Map>());
      expect((res as Map)['ok'], isTrue);
      expect(ctx.rtdbRequests, isNotEmpty);
      expect(ctx.rtdbRequests.last.url.path, '/messages/test-school/1-1/latest.json');
    });
  });

  group('BDK-R57C-03: teacher/sub-window classroom idToken bootstrap & diagnostics', () {
    test(
        'teacher write surfaces auth_token_unavailable diagnostic (no API key -> NO_TOKEN)',
        () async {
      final ctx = await _createTeacherStubCtx(
        installCloudCoreStub: false,
        apiKeyOverride: '',
      );
      addTearDown(() => _disposeCtx(ctx));

      final res = await ctx.manager.syscalls.ipcCall(
        'sys-rtdb',
        'sendClassMessage',
        <String, dynamic>{
          'schoolCode': 'test-school',
          'targetClass': '1-1',
          'text': 'no token available',
        },
      );

      expect(res, isA<Map>());
      final m = res as Map;
      expect(m['ok'], isFalse);
      expect(m['status'], 401);
      expect(m['authBlocked'], isTrue);
      expect(m['error'], 'auth_token_unavailable:NO_TOKEN');
    });

    test(
        'teacher write pre-acquires the hidden classroom idToken (single authenticated request, no 401 round-trip)',
        () async {
      final ctx = await _createTeacherStubCtx(
        installCloudCoreStub: false,
        apiKeyOverride: 'test_r57c_firebase_key',
      );
      addTearDown(() => _disposeCtx(ctx));

      final res = await ctx.manager.syscalls.ipcCall(
        'sys-rtdb',
        'sendClassMessage',
        <String, dynamic>{
          'schoolCode': 'test-school',
          'targetClass': '1-1',
          'text': 'pre-acquired token',
        },
      );

      expect(res, isA<Map>());
      expect((res as Map)['ok'], isTrue);
      expect(ctx.identityRequests, hasLength(1));
      expect(ctx.rtdbRequests, hasLength(1));
      expect(ctx.rtdbRequests.single.url.queryParameters['auth'], 'tok_hidden_101');
      expect(ctx.rtdbRequests.single.url.path, '/messages/test-school/1-1/latest.json');
    });

    test(
        'auth refresh failure code (OPERATION_NOT_ALLOWED) is reported in the write diagnostic',
        () async {
      final ctx = await _createTeacherStubCtx(
        installCloudCoreStub: false,
        apiKeyOverride: 'test_r57c_firebase_key',
        identityFailsWithOperationNotAllowed: true,
      );
      addTearDown(() => _disposeCtx(ctx));

      final res = await ctx.manager.syscalls.ipcCall(
        'sys-rtdb',
        'sendMealCall',
        <String, dynamic>{
          'schoolCode': 'test-school',
          'grade': 1,
          'classNum': 1,
          'mealMessage': '급식실로 이동해 주세요!',
        },
      );

      expect(res, isA<Map>());
      final m = res as Map;
      expect(m['ok'], isFalse);
      expect(m['status'], 401);
      expect(m['error'], 'auth_token_unavailable:OPERATION_NOT_ALLOWED');
    });
  });

  group('BDK-R57C-04: teacher-role shell & sub-window token bootstrap (source contracts)', () {
    test('sub-window app pre-acquires classroom idToken after loading local state', () {
      final root = _findRepoRoot();
      final src = File(
        '${root.path}/packages/bodock_kernel/lib/src/ui/bodock_module_sub_window_app.dart',
      ).readAsStringSync();
      final loadIdx = src.indexOf('loadLocalStateForSubWindow');
      final ensureIdx = src.indexOf('ensureClassroomAuthIdToken');
      expect(loadIdx, isNot(-1));
      expect(ensureIdx, isNot(-1),
          reason: 'sub-window must call ensureClassroomAuthIdToken');
      expect(ensureIdx, greaterThan(loadIdx));
    });

    test('teacher-role app shell acquires classroom idToken on sync and resume', () {
      final root = _findRepoRoot();
      final shell = File(
        '${root.path}/apps/bodock_class/lib/screens/bodock_class_shell.dart',
      ).readAsStringSync();
      final teacherSync = RegExp(
        r"userRole == 'teacher'[\s\S]{0,400}ensureClassroomAuthIdToken",
      );
      expect(teacherSync.hasMatch(shell), isTrue,
          reason: 'teacher role must pre-acquire classroom idToken');
      final resumeBoth = RegExp(
        r"userRole == 'class' \|\| _manager\.userRole == 'teacher'[\s\S]{0,200}ensureClassroomAuthIdToken",
      );
      expect(resumeBoth.hasMatch(shell), isTrue,
          reason: 'resume must refresh classroom idToken for teacher role too');
    });
  });

  group('BDK-R57C-05: MealCallDock/MsgDock UI reflects real RTDB sync state', () {
    testWidgets(
        'MealCallDock shows 실시간 전송 chip (not 로컬 기록) once cloud-core stub falls back to built-in sys-rtdb',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final ctx = await tester.runAsync(
        () => _createTeacherStubCtx(
          installCloudCoreStub: true,
          apiKeyOverride: 'test_r57c_firebase_key',
        ),
      );
      addTearDown(() => tester.runAsync(() => _disposeCtx(ctx!)));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockModuleView(
              manager: ctx!.manager,
              module: mealCallManifest,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('bodock_mealcall_send_button')));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('실시간 전송'), findsOneWidget);
      expect(find.text('로컬 기록'), findsNothing);
      expect(find.textContaining('실시간 전송했습니다.'), findsOneWidget);
    });

    testWidgets(
        'MsgDock sends successfully (실시간 전송 banner, no failure text) once cloud-core stub falls back',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final ctx = await tester.runAsync(
        () => _createTeacherStubCtx(
          installCloudCoreStub: true,
          apiKeyOverride: 'test_r57c_firebase_key',
        ),
      );
      addTearDown(() => tester.runAsync(() => _disposeCtx(ctx!)));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockModuleView(
              manager: ctx!.manager,
              module: msgDockManifest,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.enterText(
        find.byKey(const Key('bodock_msg_input')),
        'TC-07 classroom message test',
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('bodock_msg_send_button')));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('쪽지를 실시간 전송했습니다.'), findsOneWidget);
      expect(find.textContaining('쪽지 전송에 실패했습니다'), findsNothing);
    });
  });
}
