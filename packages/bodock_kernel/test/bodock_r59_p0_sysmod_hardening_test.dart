// TRACK82 / BDK-R59-01 ~ 05 — P0 system module host/EVC edge-case hardening
//
// R58 locked the P0 `.sys.BDM` accept/reject contract for the four P0 system
// modules (`cloud-core`, `neis`, `auth`, `school` + canonical `timetable`).
// R59 hardens the remaining runtime edge cases found in that surface:
//
//   BDK-R59-01  Root-Bridge / `.sys.BDM` IPC calls had no timeout budget: a
//               module whose `handleIpc` never completes (network hang inside
//               the module, unresolved Future) blocked every P0 IPC call
//               forever and never fell back to built-in L0. Now bounded by
//               `BodockSyscalls.evcIpcTimeout` with `module_timeout` /
//               `bridge_timeout` diagnostic reasons.
//   BDK-R59-02  Non-Map responses (bare string / JSON array / number) from
//               `auth` / `school` / `timetable` were adopted as authoritative
//               answers. They are now rejected as `non_map_response` and fall
//               back to built-in L0. `cloud-core` (`sys-rtdb.get` raw values)
//               is intentionally excluded.
//   BDK-R59-03  `sys-auth.getSession` reported `authenticated:true` with a
//               corrupt non-Map KV session; `decodeOtp` threw ArgumentError on
//               a non-6-digit code instead of `{ok:false,error:'invalid_params'}`;
//               an empty `idToken` masked a valid `auth` token and a non-String
//               `idToken` was stringified into the `?auth=` query.
//   BDK-R59-04  EVC bridge fallback (`_handleEvcFallbackIpc`) turned an L0
//               handler exception into `{ok:true, messages:[], note:<raw e>}`.
//               Now a stable `ok:false / ipc_dispatch_failed` envelope with no
//               raw exception text.
//   BDK-R59-05  Canonical `cloud-core` EVC channel routed every drive method
//               (`saveTbpLink`, `listSavedTbpLinks`, `deleteTbpLink`, ...) to
//               the `sys-rtdb` L0 default echo, and `cloud-core.listFiles`
//               always surfaced `files: []`; `sys-drive.deleteTbpLink` L0
//               omitted the documented `deletedId`/`removed` contract fields.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------------------
// Mock `.sys.BDM` helpers (same dart_eval compile + BDEC encrypt path as R58)
// ---------------------------------------------------------------------------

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

// ---------------------------------------------------------------------------
// Syscalls-level test context (same shape as R58)
// ---------------------------------------------------------------------------

class _Ctx {
  _Ctx({
    required this.abStore,
    required this.bridge,
    required this.evc,
    required this.syscalls,
    required this.tmpDir,
    required this.builtinCalls,
    required this.logs,
    required this.originalDebugPrint,
  });

  final BodockAbSlotStore abStore;
  final BodockRootBridge bridge;
  final BodockEvcRuntime evc;
  final BodockSyscalls syscalls;
  final Directory tmpDir;
  final List<String> builtinCalls;
  final List<String> logs;
  final DebugPrintCallback originalDebugPrint;
}

Future<_Ctx> _createCtx({Duration? evcIpcTimeout}) async {
  final tmpDir = await Directory.systemTemp.createTemp('bodock_r59_hardening_');
  final abStore = BodockAbSlotStore(tmpDir);
  await abStore.init();
  final bridge = BodockRootBridge();
  await bridge.init();
  final evc = BodockEvcRuntime(abStore: abStore, bridge: bridge);
  final syscalls = BodockSyscalls(
    evcRuntime: evc,
    evcIpcTimeout: evcIpcTimeout,
  );
  final builtinCalls = <String>[];
  final logs = <String>[];
  final originalDebugPrint = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    logs.add(message ?? '');
  };
  for (final canonical in BodockModuleIds.systemModules) {
    for (final alias in BodockModuleIds.aliasesFor(canonical)) {
      syscalls.registerService(alias, (method, params) async {
        builtinCalls.add('$alias.$method');
        return <String, dynamic>{
          'builtin': true,
          'service': alias,
          'method': method,
        };
      });
    }
  }
  return _Ctx(
    abStore: abStore,
    bridge: bridge,
    evc: evc,
    syscalls: syscalls,
    tmpDir: tmpDir,
    builtinCalls: builtinCalls,
    logs: logs,
    originalDebugPrint: originalDebugPrint,
  );
}

Future<void> _disposeCtx(_Ctx ctx) async {
  debugPrint = ctx.originalDebugPrint;
  ctx.evc.dispose();
  await ctx.bridge.dispose();
  if (await ctx.tmpDir.exists()) {
    await ctx.tmpDir.delete(recursive: true);
  }
}

Future<void> _withCtx(
  Future<void> Function(_Ctx ctx) body, {
  Duration? evcIpcTimeout,
}) async {
  final ctx = await _createCtx(evcIpcTimeout: evcIpcTimeout);
  try {
    await body(ctx);
  } finally {
    await _disposeCtx(ctx);
  }
}

Future<void> _installSysModule(
  _Ctx ctx,
  String moduleId,
  String source, {
  String version = '2.1.0',
}) async {
  final bytes = _compileSysBdm(moduleId: moduleId, source: source);
  await ctx.abStore.silentAbUpdate(
    moduleId: moduleId,
    tier: 'system',
    version: version,
    encryptedBytes: bytes,
  );
}

bool _isBuiltinSentinel(dynamic res) => res is Map && res['builtin'] == true;

/// Mock companion `.sys.BDM` whose `hangMethod` never completes and whose other
/// methods answer a valid domain payload.
String _hangingModuleSource({
  required String moduleId,
  required String hangMethod,
  Map<String, String> otherResponses = const {},
}) {
  final buf = StringBuffer()
    ..writeln("Future<String> getModuleId() async => '$moduleId';")
    ..writeln("Future<String> getVersion() async => '2.1.0';")
    ..writeln(
      'Future<String> handleIpc(String method, String payloadJson) async {',
    )
    ..writeln("  if (method == '$hangMethod') {")
    ..writeln('    await Future<void>.delayed(Duration(minutes: 5));')
    ..writeln("    return '{\"ok\":true,\"stub\":false}';")
    ..writeln('  }');
  otherResponses.forEach((method, payload) {
    final escaped = payload
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll(r'$', r'\$');
    buf.writeln("  if (method == '$method') {");
    buf.writeln("    return '$escaped';");
    buf.writeln('  }');
  });
  buf.writeln("  return '{\"ok\":false,\"error\":\"unknown_method\"}';");
  buf.writeln('}');
  return buf.toString();
}

// ---------------------------------------------------------------------------
// Manager-level context (path_provider mocked so `initialize()` wires the
// real `_handleEvcFallbackIpc` bridge fallback)
// ---------------------------------------------------------------------------

class _ManagerCtx {
  _ManagerCtx({
    required this.manager,
    required this.tmpDir,
    required this.urls,
  });

  final BodockModuleManager manager;
  final Directory tmpDir;
  final List<Uri> urls;
}

Future<_ManagerCtx> _createManagerCtx({
  BodockHostMode hostMode = BodockHostMode.bodockHost,
  Map<String, Object> prefs = const <String, Object>{},
  http.Client? httpClient,
  String Function(http.Request request)? httpBody,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final tmpDir = await Directory.systemTemp.createTemp('bodock_r59_mgr_');
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async => tmpDir.path);

  final urls = <Uri>[];
  final client = MockClient((request) async {
    urls.add(request.url);
    if (httpBody != null) {
      return http.Response(httpBody(request), 200);
    }
    return http.Response('{"ok":true}', 200);
  });

  final manager = BodockModuleManager(hostMode: hostMode);
  if (httpClient != null) {
    manager.syscalls.httpClientOverride = httpClient;
  } else {
    manager.syscalls.httpClientOverride = client;
  }
  await manager.initialize();
  return _ManagerCtx(manager: manager, tmpDir: tmpDir, urls: urls);
}

Future<void> _disposeManagerCtx(_ManagerCtx ctx) async {
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, null);
  ctx.manager.dispose();
  if (await ctx.tmpDir.exists()) {
    await ctx.tmpDir.delete(recursive: true);
  }
}

Future<void> _withManagerCtx(
  Future<void> Function(_ManagerCtx ctx) body, {
  BodockHostMode hostMode = BodockHostMode.bodockHost,
  Map<String, Object> prefs = const <String, Object>{},
  http.Client? httpClient,
  String Function(http.Request request)? httpBody,
}) async {
  final ctx = await _createManagerCtx(
    hostMode: hostMode,
    prefs: prefs,
    httpClient: httpClient,
    httpBody: httpBody,
  );
  try {
    await body(ctx);
  } finally {
    await _disposeManagerCtx(ctx);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});

  // =========================================================================
  // BDK-R59-01: EVC/Bridge IPC timeout budget + diagnostic telemetry
  // =========================================================================
  group('BDK-R59-01 EVC/Bridge IPC 타임아웃 + 진단', () {
    test('기본 타임아웃은 30초이고 주입 값이 우선한다', () async {
      expect(BodockSyscalls.defaultEvcIpcTimeout, const Duration(seconds: 30));
      await _withCtx((ctx) async {
        expect(ctx.syscalls.evcIpcTimeout, BodockSyscalls.defaultEvcIpcTimeout);
      });
      await _withCtx((ctx) async {
        expect(
          ctx.syscalls.evcIpcTimeout,
          const Duration(milliseconds: 120),
        );
      }, evcIpcTimeout: const Duration(milliseconds: 120));
    });

    test('school 모듈 getProfile 이 영원히 완료되지 않아도 타임아웃 후 내장 L0 로 폴백', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'school',
          _hangingModuleSource(moduleId: 'school', hangMethod: 'getProfile'),
        );

        final sw = Stopwatch()..start();
        final res = await ctx.syscalls.ipcCall('sys-school', 'getProfile', {});
        sw.stop();

        expect(_isBuiltinSentinel(res), isTrue,
            reason: 'stuck module must time out and fall back to built-in L0');
        expect(sw.elapsed, lessThan(const Duration(seconds: 3)));
        expect(ctx.builtinCalls, contains('sys-school.getProfile'));

        final rows = ctx.syscalls.sysBdmFallbackDiagnostics;
        expect(rows.length, 1);
        expect(rows.single.moduleId, 'school');
        expect(rows.single.method, 'getProfile');
        expect(rows.single.reason, BodockSysBdmFallbackReason.moduleTimeout);
        expect(rows.single.count, 1);
        expect(ctx.logs.any((l) => l.contains('module_timeout')), isTrue);
      }, evcIpcTimeout: const Duration(milliseconds: 120));
    });

    test('타임아웃 반복 시 같은 진단 행의 count 만 누적된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'school',
          _hangingModuleSource(moduleId: 'school', hangMethod: 'getProfile'),
        );

        await ctx.syscalls.ipcCall('sys-school', 'getProfile', {});
        await ctx.syscalls.ipcCall('sys-school', 'getProfile', {});
        await ctx.syscalls.ipcCall('sys-school', 'getProfile', {});

        expect(ctx.syscalls.sysBdmFallbackTotalCount, 3);
        final rows = ctx.syscalls.sysBdmFallbackDiagnostics;
        expect(rows.length, 1);
        expect(rows.single.reason, BodockSysBdmFallbackReason.moduleTimeout);
        expect(rows.single.count, 3);
        expect(
          ctx.logs.where((l) => l.contains('module_timeout')).length,
          1,
          reason: 'only the first observation of a row is logged',
        );
      }, evcIpcTimeout: const Duration(milliseconds: 120));
    });

    test('예산 안에 완료되는 느린 모듈 응답은 오탐 없이 채택된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'school',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  await Future<void>.delayed(Duration(milliseconds: 40));
  return '{"ok":true,"stub":false,"schoolId":"b123","schoolName":"한빛중학교"}';
}
''',
        );

        final res = await ctx.syscalls.ipcCall('sys-school', 'getProfile', {});
        expect(_isBuiltinSentinel(res), isFalse);
        expect(res['schoolName'], '한빛중학교');
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
        expect(ctx.syscalls.sysBdmFallbackDiagnostics, isEmpty);
      }, evcIpcTimeout: const Duration(milliseconds: 600));
    });

    test('한 메서드만 멈춘 모듈에서도 정상 메서드는 그대로 채택된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'school',
          _hangingModuleSource(
            moduleId: 'school',
            hangMethod: 'getProfile',
            otherResponses: <String, String>{
              'lookupSchool':
                  '{"ok":true,"stub":false,"found":true,"schoolId":"b123","schoolName":"한빛중학교"}',
            },
          ),
        );

        final lookup = await ctx.syscalls.ipcCall(
          'sys-school',
          'lookupSchool',
          {'schoolId': 'b123'},
        );
        expect(_isBuiltinSentinel(lookup), isFalse);
        expect(lookup['found'], isTrue);

        final profile =
            await ctx.syscalls.ipcCall('sys-school', 'getProfile', {});
        expect(_isBuiltinSentinel(profile), isTrue);

        final rows = ctx.syscalls.sysBdmFallbackDiagnostics;
        expect(rows.length, 1);
        expect(rows.single.method, 'getProfile');
        expect(rows.single.reason, BodockSysBdmFallbackReason.moduleTimeout);
      }, evcIpcTimeout: const Duration(milliseconds: 120));
    });

    test('브리지 핸들러가 완료되지 않으면 bridge_timeout 으로 기록하고 L0 로 폴백', () async {
      await _withCtx((ctx) async {
        final never = Completer<String>();
        ctx.bridge.registerIpc('neis.getMeal', (_) => never.future);

        final res = await ctx.syscalls.ipcCall('sys-neis', 'getMeal', {});
        expect(_isBuiltinSentinel(res), isTrue);
        expect(ctx.builtinCalls, contains('sys-neis.getMeal'));

        final rows = ctx.syscalls.sysBdmFallbackDiagnostics;
        expect(rows.length, 1);
        expect(rows.single.moduleId, 'neis');
        expect(rows.single.method, 'getMeal');
        expect(rows.single.reason, BodockSysBdmFallbackReason.bridgeTimeout);
        expect(ctx.logs.any((l) => l.contains('bridge_timeout')), isTrue);
      }, evcIpcTimeout: const Duration(milliseconds: 120));
    });

    test('타임아웃 진단 스냅샷·로그에 요청 payload·토큰이 남지 않는다', () async {
      await _withCtx((ctx) async {
        const marker = 'SECRET_R59_TIMEOUT_MARKER';
        await _installSysModule(
          ctx,
          'cloud-core',
          _hangingModuleSource(moduleId: 'cloud-core', hangMethod: 'get'),
        );

        final res = await ctx.syscalls.ipcCall('sys-rtdb', 'get', {
          'path': 'classrooms/secret-$marker',
          'idToken': marker,
        });
        expect(_isBuiltinSentinel(res), isTrue);

        final snapshotJson = jsonEncode(
          ctx.syscalls.sysBdmFallbackDiagnosticsSnapshot(),
        );
        expect(snapshotJson, isNot(contains(marker)));
        expect(snapshotJson, contains('module_timeout'));
        expect(ctx.logs.join('\n'), isNot(contains(marker)));
      }, evcIpcTimeout: const Duration(milliseconds: 120));
    });
  });

  // =========================================================================
  // BDK-R59-02: non-Map P0 responses rejected (`non_map_response`)
  // =========================================================================
  group('BDK-R59-02 P0 비-Map 응답 거부 (non_map_response)', () {
    test('auth 모듈이 일반 문자열을 반환하면 non_map_response 로 fallback', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'auth',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return 'not-a-json-object';
}
''',
        );

        final res = await ctx.syscalls.ipcCall('sys-auth', 'getSession', {});
        expect(_isBuiltinSentinel(res), isTrue);
        final row = ctx.syscalls.sysBdmFallbackDiagnostics.single;
        expect(row.moduleId, 'auth');
        expect(row.method, 'getSession');
        expect(row.reason, BodockSysBdmFallbackReason.nonMapResponse);
      });
    });

    test('auth 모듈이 JSON 배열을 반환해도 fallback 된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'auth',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return '[1,2,3]';
}
''',
        );

        final res = await ctx.syscalls.ipcCall('sys-auth', 'getSession', {});
        expect(_isBuiltinSentinel(res), isTrue);
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics.single.reason,
          BodockSysBdmFallbackReason.nonMapResponse,
        );
      });
    });

    test('school 모듈이 숫자만 반환하면 fallback 된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'school',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return '42';
}
''',
        );

        final res = await ctx.syscalls.ipcCall('sys-school', 'getProfile', {});
        expect(_isBuiltinSentinel(res), isTrue);
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics.single.reason,
          BodockSysBdmFallbackReason.nonMapResponse,
        );
      });
    });

    test('timetable 모듈이 배열을 반환하면 sys-timetable·timetable 별칭 모두 fallback', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'timetable',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return '[{"period":1,"subject":"수학"}]';
}
''',
        );

        final byAlias = await ctx.syscalls
            .ipcCall('sys-timetable', 'getTimetable', const {});
        final byCanonical = await ctx.syscalls
            .ipcCall('timetable', 'getTimetable', const {});
        expect(_isBuiltinSentinel(byAlias), isTrue);
        expect(_isBuiltinSentinel(byCanonical), isTrue);

        final row = ctx.syscalls.sysBdmFallbackDiagnostics.single;
        expect(row.moduleId, 'timetable');
        expect(row.method, 'getTimetable');
        expect(row.reason, BodockSysBdmFallbackReason.nonMapResponse);
        expect(row.count, 2);
      });
    });

    test('sys-auth / sys-school 같은 legacy 별칭 호출도 동일하게 거부된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'auth',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return 'oops';
}
''',
        );

        final res = await ctx.syscalls.ipcCall('sys-auth', 'getSession', {});
        expect(_isBuiltinSentinel(res), isTrue);
        expect(ctx.builtinCalls, contains('sys-auth.getSession'));
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics.single.reason,
          BodockSysBdmFallbackReason.nonMapResponse,
        );
      });
    });

    test('neis 비-Map 응답은 기존 neis_non_map 사유를 유지한다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'neis',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return 'not-a-timetable';
}
''',
        );

        final res =
            await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
        expect(_isBuiltinSentinel(res), isTrue);
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics.single.reason,
          BodockSysBdmFallbackReason.neisNonMap,
        );
      });
    });

    test('cloud-core(sys-rtdb.get) 의 배열/원시 값 응답은 계속 채택된다 (오탐 금지)', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'cloud-core',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  if (method == 'get') return '[1,2,3]';
  if (method == 'getState') return 'plain-value';
  return '{"ok":true,"stub":false,"saved":true,"status":200}';
}
''',
        );

        final listValue =
            await ctx.syscalls.ipcCall('sys-rtdb', 'get', const {});
        expect(listValue, <dynamic>[1, 2, 3]);
        final primitive =
            await ctx.syscalls.ipcCall('sys-cloud', 'getState', const {});
        expect(primitive, 'plain-value');
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
        expect(ctx.builtinCalls, isEmpty);
      });
    });

    test('실구현 Map 응답(auth·school·timetable)은 계속 오탐 없이 채택된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'auth',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"ok":true,"stub":false,"authenticated":true,"expired":false,"session":{"uid":"u1"}}';
}
''',
        );
        await _installSysModule(
          ctx,
          'school',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"ok":true,"stub":false,"schoolId":"b123","schoolName":"한빛중학교"}';
}
''',
        );
        await _installSysModule(
          ctx,
          'timetable',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"ok":true,"stub":false,"origin":"comcigan","periods":[{"subject":"수학"}],"days":[[{"subject":"수학"}]]}';
}
''',
        );

        final auth = await ctx.syscalls.ipcCall('sys-auth', 'getSession', {});
        final school =
            await ctx.syscalls.ipcCall('sys-school', 'getProfile', {});
        final tt = await ctx.syscalls
            .ipcCall('sys-timetable', 'getTimetable', const {});

        expect(_isBuiltinSentinel(auth), isFalse);
        expect(auth['authenticated'], isTrue);
        expect(_isBuiltinSentinel(school), isFalse);
        expect(school['schoolName'], '한빛중학교');
        expect(_isBuiltinSentinel(tt), isFalse);
        expect(tt['origin'], 'comcigan');

        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
        expect(ctx.builtinCalls, isEmpty);
      });
    });
  });

  // =========================================================================
  // BDK-R59-03: auth session KV / OTP / idToken boundary
  // =========================================================================
  group('BDK-R59-03 auth 세션·OTP·idToken 경계', () {
    test('손상된 KV 세션(문자열)은 authenticated=false·session=null 로 정규화된다', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_kv_sys-auth_session_v1': jsonEncode('corrupt-session'),
      });
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await manager.syscalls.ipcCall('sys-auth', 'getSession', {});
      expect(res, isA<Map>());
      final map = res as Map;
      expect(map['authenticated'], isFalse);
      expect(map['expired'], isFalse);
      expect(map['session'], isNull);
      expect(manager.syscalls.sysBdmFallbackTotalCount, 0);
    });

    test('손상된 KV 세션(배열)도 동일하게 정규화된다', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_kv_sys-auth_session_v1': jsonEncode(<dynamic>[1, 2, 3]),
      });
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await manager.syscalls.ipcCall('sys-auth', 'getSession', {});
      final map = res as Map;
      expect(map['authenticated'], isFalse);
      expect(map['session'], isNull);
    });

    test('정상 세션 KV 는 authenticated=true 와 세션 맵을 그대로 유지한다', () async {
      final futureMs =
          DateTime.now().millisecondsSinceEpoch + const Duration(hours: 1).inMilliseconds;
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_kv_sys-auth_session_v1': jsonEncode(<String, dynamic>{
          'accessToken': 'tok_kv',
          'uid': 'u1',
          'expiresAt': futureMs,
        }),
      });
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await manager.syscalls.ipcCall('sys-auth', 'getSession', {});
      final map = res as Map;
      expect(map['authenticated'], isTrue);
      expect(map['expired'], isFalse);
      expect(map['session'], isA<Map>());
      expect((map['session'] as Map)['accessToken'], 'tok_kv');
    });

    test('만료된 세션은 expired=true · authenticated=false', () async {
      final pastMs =
          DateTime.now().millisecondsSinceEpoch - const Duration(minutes: 1).inMilliseconds;
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_kv_sys-auth_session_v1': jsonEncode(<String, dynamic>{
          'accessToken': 'tok_old',
          'expiresAt': pastMs,
        }),
      });
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final res = await manager.syscalls.ipcCall('sys-auth', 'getSession', {});
      final map = res as Map;
      expect(map['authenticated'], isFalse);
      expect(map['expired'], isTrue);
      expect(map['session'], isNull);
    });

    test('decodeOtp 는 6자리가 아니면 throw 대신 ok:false / invalid_params', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      for (final bad in const <String>['', '123', '12345', '1234567']) {
        final res = await manager.syscalls.ipcCall(
          'sys-auth',
          'decodeOtp',
          <String, dynamic>{'code': bad},
        );
        expect(res, <String, dynamic>{'ok': false, 'error': 'invalid_params'},
            reason: 'code="$bad" must return the contract error envelope');
      }
      // Non-string code is coerced, never thrown.
      final weird = await manager.syscalls.ipcCall(
        'sys-auth',
        'decodeOtp',
        <String, dynamic>{'code': 123456},
      );
      expect(weird, isA<Map>());
      expect((weird as Map)['cloudId'], isNotNull);

      // Valid OTP still round-trips.
      final otp = await manager.syscalls.ipcCall(
        'sys-auth',
        'encodeOtp',
        <String, dynamic>{'cloudId': '07', 'totp': '4821'},
      );
      final decoded = await manager.syscalls.ipcCall(
        'sys-auth',
        'decodeOtp',
        <String, dynamic>{'code': otp['code']},
      );
      expect((decoded as Map)['cloudId'], '07');
      expect(decoded['totp'], '4821');
    });

    test('빈 idToken 이 유효한 auth 토큰을 가리지 않는다 (sys-rtdb.get)', () async {
      await _withManagerCtx((ctx) async {
        final res = await ctx.manager.syscalls.ipcCall('sys-rtdb', 'get', {
          'path': 'probe/empty-idtoken',
          'idToken': '',
          'auth': 'tok_auth_99',
        });
        expect(res, isA<Map>());
        expect(ctx.urls, isNotEmpty);
        expect(ctx.urls.last.queryParameters['auth'], 'tok_auth_99');
      });
    });

    test('비문자 idToken(Map 등)은 무시되고 유효한 auth 토큰이 쓰인다', () async {
      await _withManagerCtx((ctx) async {
        await ctx.manager.syscalls.ipcCall('sys-rtdb', 'get', {
          'path': 'probe/nonstring-idtoken',
          'idToken': <String, dynamic>{'token': 'x'},
          'auth': 'tok_auth_99',
        });
        expect(ctx.urls, isNotEmpty);
        expect(ctx.urls.last.queryParameters['auth'], 'tok_auth_99');
      });
    });

    test('명시 idToken 문자열은 관리자 토큰보다 계속 우선한다', () async {
      await _withManagerCtx((ctx) async {
        ctx.manager.setClassroomAuthIdToken(
          'tok_manager',
          session: BodockClassroomAuthSession(
            uid: 'u1',
            idToken: 'tok_manager',
            refreshToken: 'rt1',
            email: '',
            expiresAtMs: DateTime.now().millisecondsSinceEpoch +
                const Duration(hours: 1).inMilliseconds,
          ),
        );
        await ctx.manager.syscalls.ipcCall('sys-rtdb', 'get', {
          'path': 'probe/override',
          'idToken': 'tok_override',
          'auth': 'tok_auth_99',
        });
        expect(ctx.urls.last.queryParameters['auth'], 'tok_override');
      });
    });

    test('빈 idToken·auth 모두 없으면 기존 관리자 토큰을 쓴다', () async {
      await _withManagerCtx((ctx) async {
        ctx.manager.setClassroomAuthIdToken(
          'tok_manager',
          session: BodockClassroomAuthSession(
            uid: 'u1',
            idToken: 'tok_manager',
            refreshToken: 'rt1',
            email: '',
            expiresAtMs: DateTime.now().millisecondsSinceEpoch +
                const Duration(hours: 1).inMilliseconds,
          ),
        );
        await ctx.manager.syscalls.ipcCall('sys-rtdb', 'get', {
          'path': 'probe/fallback-manager-token',
          'idToken': '   ',
        });
        expect(ctx.urls.last.queryParameters['auth'], 'tok_manager');
      });
    });

    test('sendClassMessage 중첩 set 호출도 빈 idToken 뒤의 auth 토큰을 전달한다', () async {
      await _withManagerCtx((ctx) async {
        final res = await ctx.manager.syscalls.ipcCall(
          'sys-rtdb',
          'sendClassMessage',
          <String, dynamic>{
            'schoolCode': 's',
            'targetClass': '1-1',
            'text': '빈 idToken 뒤 auth 토큰',
            'idToken': '',
            'auth': 'tok_auth_99',
          },
        );
        expect((res as Map)['ok'], isTrue);
        final puts = ctx.urls
            .where((u) => u.path.endsWith('/messages/s/1-1/latest.json'))
            .toList();
        expect(puts, hasLength(1));
        expect(puts.single.queryParameters['auth'], 'tok_auth_99');
      });
    });
  });

  // =========================================================================
  // BDK-R59-04: EVC bridge fallback error envelope
  // =========================================================================
  group('BDK-R59-04 EVC 브리지 폴백 오류 계약', () {
    test('standalone: L0 핸들러가 없으면 ok:true 빈 성공이 아니라 ipc_dispatch_failed', () async {
      await _withManagerCtx((ctx) async {
        final rt = ctx.manager.evcRuntime;
        expect(rt, isNotNull);
        final raw = await rt!.bridge.invokeBridge(
          'ipc.call',
          jsonEncode(<String, dynamic>{
            'channel': 'auth.getSession',
            'payload': <String, dynamic>{},
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'probe',
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        expect(decoded['ok'], isFalse);
        expect(decoded['error'], 'ipc_dispatch_failed');
        expect(decoded['hostMode'], 'standalone');
        expect(decoded.containsKey('note'), isFalse);
        expect(decoded.containsKey('messages'), isFalse);
        expect(decoded.containsKey('items'), isFalse);
        expect(decoded['message'], isA<String>());
      }, hostMode: BodockHostMode.standalone);
    });

    test('예외 원문·요청 파라미터가 브리지 응답에 노출되지 않는다', () async {
      await _withManagerCtx((ctx) async {
        const marker = 'SECRET_R59_BRIDGE_MARKER';
        final rt = ctx.manager.evcRuntime!;
        final raw = await rt.bridge.invokeBridge(
          'ipc.call',
          jsonEncode(<String, dynamic>{
            'channel': 'school.getProfile',
            'payload': <String, dynamic>{'idToken': marker, 'token': marker},
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'probe',
        );
        expect(raw, isNot(contains(marker)));
        expect(raw, isNot(contains('Bodock IPC service not registered')));
        expect(raw, isNot(contains('Bad state')));
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        expect(decoded['ok'], isFalse);
        expect(decoded['error'], 'ipc_dispatch_failed');
      }, hostMode: BodockHostMode.standalone);
    });

    test('host 모드: 브리지 폴백은 정상 L0 결과를 그대로 data 로 감싼다', () async {
      await _withManagerCtx((ctx) async {
        final rt = ctx.manager.evcRuntime!;
        final raw = await rt.bridge.invokeBridge(
          'ipc.call',
          jsonEncode(<String, dynamic>{
            'channel': 'auth.decodeOtp',
            'payload': <String, dynamic>{'code': '123'},
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'probe',
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        expect(decoded['ok'], isTrue);
        final data = decoded['data'] as Map<String, dynamic>;
        expect(data['ok'], isFalse);
        expect(data['error'], 'invalid_params');
      });
    });

    test('실패한 브리지 폴백은 진단 로그를 남기되 요청 파라미터·토큰은 남기지 않는다', () async {
      await _withManagerCtx((ctx) async {
        const marker = 'SECRET_R59_LOG_MARKER';
        final logs = <String>[];
        final original = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          logs.add(message ?? '');
        };
        try {
          final rt = ctx.manager.evcRuntime!;
          await rt.bridge.invokeBridge(
            'ipc.call',
            jsonEncode(<String, dynamic>{
              'channel': 'class-messaging.getMessages',
              'payload': <String, dynamic>{'token': marker, 'idToken': marker},
            }),
            callerTier: BodockTier.first,
            callerModuleId: 'probe',
          );
        } finally {
          debugPrint = original;
        }
        final joined = logs.join('\n');
        expect(joined, contains('_handleEvcFallbackIpc failed'));
        expect(joined, isNot(contains(marker)));
      }, hostMode: BodockHostMode.standalone);
    });
  });

  // =========================================================================
  // BDK-R59-05: canonical `cloud-core` channel routing
  // =========================================================================
  group('BDK-R59-05 cloud-core 정규 채널 라우팅', () {
    const sampleUrl = 'https://example.com/r59-tbp-link';

    test('cloud-core.saveTbpLink 가 sys-drive L0 로 라우팅되어 파일 엔트리를 반환한다', () async {
      await _withManagerCtx((ctx) async {
        final rt = ctx.manager.evcRuntime!;
        final raw = await rt.bridge.invokeBridge(
          'ipc.call',
          jsonEncode(<String, dynamic>{
            'channel': 'cloud-core.saveTbpLink',
            'payload': <String, dynamic>{
              'title': 'R59 교과서',
              'url': sampleUrl,
            },
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'probe',
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        expect(decoded['ok'], isTrue);
        final data = decoded['data'] as Map<String, dynamic>;
        expect(data['ok'], isTrue);
        expect(data.containsKey('service'), isFalse,
            reason: 'must not be the sys-rtdb default echo');
        final file = data['file'] as Map<String, dynamic>;
        expect(file['tbpUrl'], sampleUrl);
        expect(file['id'].toString(), startsWith('tbp_'));
      });
    });

    test('cloud-core.listSavedTbpLinks 가 저장된 TBP 링크를 반환한다', () async {
      await _withManagerCtx((ctx) async {
        await ctx.manager.syscalls.ipcCall(
          'sys-drive',
          'saveTbpLink',
          <String, dynamic>{'title': '저장 링크', 'url': sampleUrl},
        );
        final rt = ctx.manager.evcRuntime!;
        final raw = await rt.bridge.invokeBridge(
          'ipc.call',
          jsonEncode(<String, dynamic>{
            'channel': 'cloud-core.listSavedTbpLinks',
            'payload': <String, dynamic>{},
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'probe',
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        expect(decoded['ok'], isTrue);
        final data = decoded['data'] as Map<String, dynamic>;
        expect(data['ok'], isTrue);
        expect(data.containsKey('service'), isFalse);
        final files = data['files'] as List<dynamic>;
        expect(files, isNotEmpty);
        expect((files.first as Map)['tbpUrl'], sampleUrl);
      });
    });

    test('cloud-core.listFiles 상단 files 가 실제 파일 목록을 담는다', () async {
      await _withManagerCtx((ctx) async {
        await ctx.manager.syscalls.ipcCall(
          'sys-drive',
          'saveTbpLink',
          <String, dynamic>{'title': '목록 링크', 'url': sampleUrl},
        );
        final rt = ctx.manager.evcRuntime!;
        final raw = await rt.bridge.invokeBridge(
          'ipc.call',
          jsonEncode(<String, dynamic>{
            'channel': 'cloud-core.listFiles',
            'payload': <String, dynamic>{'folder': 'bst-save'},
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'probe',
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        expect(decoded['ok'], isTrue);
        final files = decoded['files'] as List<dynamic>;
        expect(files, isNotEmpty,
            reason: 'top-level files must come from the L0 map, not be []');
        final data = decoded['data'] as Map<String, dynamic>;
        expect((data['files'] as List).length, files.length);
        expect(
          files.any((f) => (f as Map)['tbpUrl'] == sampleUrl),
          isTrue,
        );
      });
    });

    test('cloud-core.get 등 RTDB 메서드는 계속 sys-rtdb 로 라우팅된다', () async {
      await _withManagerCtx(
        (ctx) async {
          final rt = ctx.manager.evcRuntime!;
          final raw = await rt.bridge.invokeBridge(
            'ipc.call',
            jsonEncode(<String, dynamic>{
              'channel': 'cloud-core.get',
              'payload': <String, dynamic>{'path': 'probe/r59'},
            }),
            callerTier: BodockTier.first,
            callerModuleId: 'probe',
          );
          final decoded = jsonDecode(raw) as Map<String, dynamic>;
          expect(decoded['ok'], isTrue);
          expect(decoded['data'], <String, dynamic>{'hello': 'r59'});
        },
        httpBody: (request) => '{"hello":"r59"}',
      );
    });

    test('sys-drive.deleteTbpLink L0 응답이 계약 필드(deletedId·removed)를 포함한다', () async {
      await _withManagerCtx((ctx) async {
        final saved = await ctx.manager.syscalls.ipcCall(
          'sys-drive',
          'saveTbpLink',
          <String, dynamic>{'title': '삭제 대상', 'url': sampleUrl},
        ) as Map;
        final id = (saved['file'] as Map)['id'] as String;
        final deleted = await ctx.manager.syscalls.ipcCall(
          'sys-drive',
          'deleteTbpLink',
          <String, dynamic>{'id': id},
        ) as Map;
        expect(deleted['ok'], isTrue);
        expect(deleted['id'], id);
        expect(deleted['deletedId'], id);
        expect(deleted['removed'], isTrue);
      });
    });

    test('cloud-core.deleteTbpLink 도 같은 계약 응답을 반환한다', () async {
      await _withManagerCtx((ctx) async {
        final saved = await ctx.manager.syscalls.ipcCall(
          'sys-drive',
          'saveTbpLink',
          <String, dynamic>{'title': '정규 채널 삭제', 'url': sampleUrl},
        ) as Map;
        final id = (saved['file'] as Map)['id'] as String;
        final rt = ctx.manager.evcRuntime!;
        final raw = await rt.bridge.invokeBridge(
          'ipc.call',
          jsonEncode(<String, dynamic>{
            'channel': 'cloud-core.deleteTbpLink',
            'payload': <String, dynamic>{'id': id},
          }),
          callerTier: BodockTier.first,
          callerModuleId: 'probe',
        );
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        expect(decoded['ok'], isTrue);
        final data = decoded['data'] as Map<String, dynamic>;
        expect(data['ok'], isTrue);
        expect(data['deletedId'], id);
        expect(data['removed'], isTrue);
      });
    });
  });
}
