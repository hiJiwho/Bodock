// TRACK77 / BDK-R58-01 · BDK-R58-02 regression + P0 system-module contract suite
//
// The four P0 `tier:system` `.sys.BDM` modules (`cloud-core`, `neis`, `auth`,
// `school`) are published as v2.0.0 echo stubs today (see track 73
// `BODOCK_STORE_SYSMOD_AUDIT.md`). When the store replaces each one with a real
// implementation, it MUST keep working without breaking the kernel:
//
//   * stub state  -> every P0 built-in L0 method still runs (safe fallback),
//                    and BDK-R58-01 records a deduplicated, PII-free fallback
//                    diagnostic row (moduleId, method, reason only).
//   * real state (`stub:false` + domain payload) -> every P0 method is adopted
//                    with zero false fallbacks and zero diagnostic rows.
//   * error / offline contract -> `ok:false` / `error` / untrusted `origin`
//                    falls back to the built-in L0 handler (resilience net).
//
// Covered P0 method contracts (47 total):
//   cloud-core  31 = sys-rtdb 13 (get,set,patch,remove,checkInClassroomOnce,
//                    listOnlineClassrooms,sendMealCall,cancelMealCall,
//                    sendClassMessage,updateClassMessagePin,deleteClassMessage,
//                    getClassTasks,setClassTasks)
//                  + sys-drive 18 (ensureStandardFolders,saveTbpLink,
//                    saveTbpState,loadTbpState,updateTbpLink,deleteTbpLink,
//                    listSavedTbpLinks,listFolder,listFiles,downloadFile,
//                    refreshToken,uploadFile,uploadPen,uploadTbp,deleteFile,
//                    deleteTbpCascade,renameFile,createMirroredFolder)
//   neis         4 = getMeal,getMonthMeals,getSchedule,getTimetable
//   auth         8 = getSession,setSession,startTeacherGoogleLogin,logout,
//                    encodeOtp,decodeOtp,createQrPairSession,pollQrPairSession
//   school       4 = lookupSchool,getProfile,getBellSchedule,setProfile
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------------------
// Mock `.sys.BDM` helpers (same dart_eval compile + BDEC encrypt path as R57d)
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

String _dartStringLiteral(String raw) => raw
    .replaceAll(r'\', r'\\')
    .replaceAll("'", r"\'")
    .replaceAll(r'$', r'\$');

/// Generates a real-implementation-shaped `.sys.BDM` mock: every listed method
/// answers its exact JSON contract, anything else answers `ok:false`.
String _realModuleSource(String moduleId, Map<String, String> responses) {
  final buf = StringBuffer()
    ..writeln("Future<String> getModuleId() async => '$moduleId';")
    ..writeln("Future<String> getVersion() async => '2.1.0';")
    ..writeln(
      "Future<String> onBoot() async => "
      "'{\"ok\":true,\"module\":\"$moduleId\",\"stub\":false}';",
    )
    ..writeln(
      'Future<String> handleIpc(String method, String payloadJson) async {',
    );
  responses.forEach((method, payload) {
    buf.writeln("  if (method == '${_dartStringLiteral(method)}') {");
    buf.writeln("    return '${_dartStringLiteral(payload)}';");
    buf.writeln('  }');
  });
  buf.writeln("  return '{\"ok\":false,\"error\":\"unknown_method\"}';");
  buf.writeln('}');
  return buf.toString();
}

String _plainEchoSource(String moduleId) => '''
Future<String> getVersion() async => '2.0.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"ok":true,"module":"$moduleId","method":"' + method + '"}';
}
''';

// --- Exact v2.0.0 published stub contracts (BODOCK_STORE_SYSMOD_AUDIT §3) ---

const String _cloudCoreStubSource = '''
Future<String> getVersion() async => '2.0.0';
Future<String> handleIpc(String method, String payloadJson) async {
  if (method == 'listFiles') {
    return '{"ok":false,"error":"missing_access_token","files":[]}';
  }
  if (method == 'getState') {
    return '{"ok":true,"value":null}';
  }
  return '{"ok":true,"module":"cloud-core","method":"' + method + '"}';
}
''';

const String _neisStubSource = '''
Future<String> getVersion() async => '2.0.0';
Future<String> onBoot() async =>
    '{"ok":true,"module":"neis","kstDate":"20261228"}';
Future<String> handleIpc(String method, String payloadJson) async {
  if (method == 'getMeal') {
    return '{"ok":true,"ymd":"20261228","dishes":[],"source":"empty_code"}';
  }
  if (method == 'getSchedule') {
    return '{"ok":true,"ymd":"20261228","events":[]}';
  }
  return '{"ok":true,"module":"neis","method":"' + method +
      '","kstDate":"20261228"}';
}
''';

const String _authStubSource = '''
Future<String> getVersion() async => '2.0.0';
Future<String> handleIpc(String method, String payloadJson) async {
  if (method == 'getSession') {
    return '{"ok":true,"value":null}';
  }
  return '{"ok":true,"module":"auth","method":"' + method + '"}';
}
''';

const String _schoolStubSource = '''
Future<String> getVersion() async => '2.0.0';
Future<String> handleIpc(String method, String payloadJson) async {
  if (method == 'getProfile') {
    return '{"ok":true,"value":null}';
  }
  return '{"ok":true,"module":"school","method":"' + method + '"}';
}
''';

// --- 47 P0 method contracts --------------------------------------------------

const List<String> _rtdbMethods = <String>[
  'get',
  'set',
  'patch',
  'remove',
  'checkInClassroomOnce',
  'listOnlineClassrooms',
  'sendMealCall',
  'cancelMealCall',
  'sendClassMessage',
  'updateClassMessagePin',
  'deleteClassMessage',
  'getClassTasks',
  'setClassTasks',
];

const List<String> _driveMethods = <String>[
  'ensureStandardFolders',
  'saveTbpLink',
  'saveTbpState',
  'loadTbpState',
  'updateTbpLink',
  'deleteTbpLink',
  'listSavedTbpLinks',
  'listFolder',
  'listFiles',
  'downloadFile',
  'refreshToken',
  'uploadFile',
  'uploadPen',
  'uploadTbp',
  'deleteFile',
  'deleteTbpCascade',
  'renameFile',
  'createMirroredFolder',
];

const List<String> _neisMethods = <String>[
  'getMeal',
  'getMonthMeals',
  'getSchedule',
  'getTimetable',
];

const List<String> _authMethods = <String>[
  'getSession',
  'setSession',
  'startTeacherGoogleLogin',
  'logout',
  'encodeOtp',
  'decodeOtp',
  'createQrPairSession',
  'pollQrPairSession',
];

const List<String> _schoolMethods = <String>[
  'lookupSchool',
  'getProfile',
  'getBellSchedule',
  'setProfile',
];

// --- Real-implementation-shaped payloads (the contract real .sys.BDM must meet)

const Map<String, String> _cloudCoreRealPayloads = <String, String>{
  // sys-rtdb (13)
  'get': '{"ok":true,"stub":false,"value":{"notice":"겨울방학 안내"}}',
  'set': '{"ok":true,"stub":false,"saved":true,"status":200}',
  'patch': '{"ok":true,"stub":false,"saved":true,"status":200}',
  'remove': '{"ok":true,"stub":false,"removed":true,"status":200}',
  'checkInClassroomOnce':
      '{"ok":true,"stub":false,"checkedIn":true,"path":"classrooms/b123/online"}',
  'listOnlineClassrooms':
      '{"ok":true,"stub":false,"schoolCode":"b123","online":[{"classId":"1-1","ts":1766000000000}]}',
  'sendMealCall': '{"ok":true,"stub":false,"callId":"call-1","sent":true}',
  'cancelMealCall':
      '{"ok":true,"stub":false,"callId":"call-1","cancelled":true}',
  'sendClassMessage':
      '{"ok":true,"stub":false,"messageId":"msg-1","sent":true}',
  'updateClassMessagePin':
      '{"ok":true,"stub":false,"messageId":"msg-1","pinned":true}',
  'deleteClassMessage':
      '{"ok":true,"stub":false,"messageId":"msg-1","deleted":true}',
  'getClassTasks':
      '{"ok":true,"stub":false,"items":[{"id":"t1","text":"교과서 준비"}],"updatedAt":1766000000000}',
  'setClassTasks':
      '{"ok":true,"stub":false,"path":"classTasks/b123/1-1"}',
  // sys-drive (18)
  'ensureStandardFolders':
      '{"ok":true,"stub":false,"origin":"drive","folders":{"tbp":"id-1"}}',
  'saveTbpLink':
      '{"ok":true,"stub":false,"file":{"id":"f1","name":"수업.tbp","webViewLink":"https://drive.invalid/f1"}}',
  'saveTbpState':
      '{"ok":true,"stub":false,"saved":true,"origin":"drive"}',
  'loadTbpState':
      '{"ok":true,"stub":false,"origin":"drive","state":{"pages":3}}',
  'updateTbpLink':
      '{"ok":true,"stub":false,"file":{"id":"f1","name":"수업.tbp"}}',
  'deleteTbpLink': '{"ok":true,"stub":false,"deletedId":"tbp-1"}',
  'listSavedTbpLinks':
      '{"ok":true,"stub":false,"links":[{"id":"tbp-1","name":"수업.tbp"}]}',
  'listFolder':
      '{"ok":true,"stub":false,"files":[{"id":"f1","name":"수업.tbp"}]}',
  'listFiles':
      '{"ok":true,"stub":false,"files":[{"id":"f1","name":"수업.tbp"}]}',
  'downloadFile':
      '{"ok":true,"stub":false,"bytes":[1,2,3],"name":"수업.tbp"}',
  'refreshToken': '{"ok":true,"stub":false,"refreshed":true}',
  'uploadFile':
      '{"ok":true,"stub":false,"file":{"id":"f2","name":"자료.pdf"}}',
  'uploadPen':
      '{"ok":true,"stub":false,"file":{"id":"f3","name":"판서.pen"}}',
  'uploadTbp':
      '{"ok":true,"stub":false,"file":{"id":"f4","name":"수업.tbp"}}',
  'deleteFile': '{"ok":true,"stub":false,"deletedId":"f2"}',
  'deleteTbpCascade':
      '{"ok":true,"stub":false,"deletedId":"tbp-1","deletedCount":2}',
  'renameFile':
      '{"ok":true,"stub":false,"file":{"id":"f2","name":"자료-수정.pdf"}}',
  'createMirroredFolder':
      '{"ok":true,"stub":false,"folder":{"id":"d1","name":"Bodock"}}',
};

const Map<String, String> _neisRealPayloads = <String, String>{
  'getMeal':
      '{"ok":true,"stub":false,"origin":"neis","ymd":"20261228","dishes":["현미밥","김치찌개"],"calories":"512 kcal","nutritionItems":[{"label":"탄수화물","value":"70g"}]}',
  'getMonthMeals':
      '{"ok":true,"stub":false,"origin":"neis","meals":{"20261228":{"dishes":["현미밥","김치찌개"]}}}',
  'getSchedule':
      '{"ok":true,"stub":false,"origin":"neis","events":[{"ymd":"20261228","title":"겨울방학식"}]}',
  'getTimetable':
      '{"ok":true,"stub":false,"origin":"comcigan","periods":[{"period":1,"subject":"수학"}]}',
};

const Map<String, String> _authRealPayloads = <String, String>{
  'getSession':
      '{"ok":true,"stub":false,"authenticated":true,"expired":false,"session":{"uid":"u1","teacherName":"김교사","schoolId":"b123"}}',
  'setSession': '{"ok":true,"stub":false,"authenticated":true}',
  'startTeacherGoogleLogin':
      '{"ok":true,"stub":false,"success":true,"teacherName":"김교사","schoolName":"한빛중학교","schoolId":"b123"}',
  'logout': '{"ok":true,"stub":false,"authenticated":false}',
  'encodeOtp': '{"ok":true,"stub":false,"code":"123456","minuteBucket":2}',
  'decodeOtp':
      '{"ok":true,"stub":false,"cloudId":"07","totp":"4821","minuteBucket":2}',
  'createQrPairSession':
      '{"ok":true,"stub":false,"sessionId":"qr_abc123","pairUrl":"https://pair.invalid/qr_abc123","status":"pending","expiresAt":1766000600000}',
  'pollQrPairSession':
      '{"ok":true,"stub":false,"sessionId":"qr_abc123","status":"approved"}',
};

const Map<String, String> _schoolRealPayloads = <String, String>{
  'lookupSchool':
      '{"ok":true,"stub":false,"found":true,"schoolId":"b123","schoolName":"한빛중학교","comciganCode":1234,"atptCode":"B10","sdSchulCode":"12345"}',
  'getProfile':
      '{"ok":true,"stub":false,"role":"teacher","schoolId":"b123","schoolName":"한빛중학교","schoolCode":"12345","grade":1,"classNo":1,"timeSettings":{"period1Start":"09:00"},"bellSchedule":{"period1Start":"09:00"}}',
  'getBellSchedule':
      '{"ok":true,"stub":false,"schoolId":"b123","schoolName":"한빛중학교","timeSettings":{"period1Start":"09:00"},"bellSchedule":{"period1Start":"09:00"}}',
  'setProfile':
      '{"ok":true,"stub":false,"profile":{"schoolId":"b123","schoolName":"한빛중학교"}}',
};

// ---------------------------------------------------------------------------
// Test context
// ---------------------------------------------------------------------------

class _Clock {
  DateTime value = DateTime.utc(2026, 12, 28, 3, 0, 0);
}

class _Ctx {
  _Ctx({
    required this.abStore,
    required this.bridge,
    required this.evc,
    required this.syscalls,
    required this.tmpDir,
    required this.builtinCalls,
    required this.clock,
    required this.logs,
    required this.originalDebugPrint,
  });

  final BodockAbSlotStore abStore;
  final BodockRootBridge bridge;
  final BodockEvcRuntime evc;
  final BodockSyscalls syscalls;
  final Directory tmpDir;
  final List<String> builtinCalls;
  final _Clock clock;
  final List<String> logs;
  final DebugPrintCallback originalDebugPrint;
}

Future<_Ctx> _createCtx() async {
  final tmpDir =
      await Directory.systemTemp.createTemp('bodock_r58_p0_contracts_');
  final abStore = BodockAbSlotStore(tmpDir);
  await abStore.init();
  final bridge = BodockRootBridge();
  await bridge.init();
  final evc = BodockEvcRuntime(abStore: abStore, bridge: bridge);
  final clock = _Clock();
  final syscalls = BodockSyscalls(
    evcRuntime: evc,
    utcNow: () => clock.value,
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
    clock: clock,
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

Future<void> _withCtx(Future<void> Function(_Ctx ctx) body) async {
  final ctx = await _createCtx();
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
  String version = '2.0.0',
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

/// Calls every method and reports which ones did NOT fall back to built-in L0.
Future<List<String>> _assertAllFallback(
  _Ctx ctx,
  String service,
  List<String> methods,
) async {
  final failures = <String>[];
  for (final method in methods) {
    ctx.builtinCalls.clear();
    final res = await ctx.syscalls.ipcCall(service, method, const {});
    if (!_isBuiltinSentinel(res)) {
      failures.add('$service.$method -> $res');
    }
  }
  return failures;
}

/// Calls every method and reports which ones were NOT adopted verbatim from
/// the module payload (or which needlessly invoked the built-in handler).
Future<List<String>> _assertAllAdopted(
  _Ctx ctx,
  String service,
  List<String> methods,
  Map<String, String> payloads,
) async {
  final failures = <String>[];
  for (final method in methods) {
    ctx.builtinCalls.clear();
    final res = await ctx.syscalls.ipcCall(service, method, const {});
    final expected = payloads[method]!;
    if (jsonEncode(res) != jsonEncode(jsonDecode(expected))) {
      failures.add('$service.$method -> $res');
    }
    if (ctx.builtinCalls.isNotEmpty) {
      failures.add('$service.$method invoked built-in ${ctx.builtinCalls}');
    }
  }
  return failures;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});

  // =========================================================================
  // P0 ① cloud-core (sys-rtdb 13 + sys-drive 18 = 31 contracts)
  // =========================================================================
  group('BDK-R58 P0 cloud-core 계약', () {
    test('스텁(v2.0.0) — 31개 메서드 전부 내장 L0 로 안전 fallback + 진단 31행', () async {
      await _withCtx((ctx) async {
        await _installSysModule(ctx, 'cloud-core', _cloudCoreStubSource);

        final rtdbFailures = await _assertAllFallback(ctx, 'sys-rtdb', _rtdbMethods);
        final driveFailures = await _assertAllFallback(ctx, 'sys-drive', _driveMethods);
        expect(rtdbFailures, isEmpty);
        expect(driveFailures, isEmpty);
        expect(ctx.builtinCalls, isNotEmpty);

        expect(ctx.syscalls.sysBdmFallbackTotalCount, 31);
        final rows = ctx.syscalls.sysBdmFallbackDiagnostics;
        expect(rows.length, 31, reason: '31 distinct (moduleId, method, reason) rows');
        expect(rows.every((r) => r.moduleId == 'cloud-core'), isTrue);
        expect(rows.every((r) => r.count == 1), isTrue);
        expect(ctx.syscalls.sysBdmFallbackDroppedCount, 0);

        final listFiles = rows.firstWhere((r) => r.method == 'listFiles');
        expect(listFiles.reason, BodockSysBdmFallbackReason.okFalse);
        expect(rows.firstWhere((r) => r.method == 'set').reason,
            BodockSysBdmFallbackReason.genericEcho);
        expect(rows.firstWhere((r) => r.method == 'get').reason,
            BodockSysBdmFallbackReason.genericEcho);
      });
    });

    test('실구현(stub:false) — 31개 도메인 응답 전부 오탐 없이 채택 + 진단 0', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'cloud-core',
          _realModuleSource('cloud-core', _cloudCoreRealPayloads),
          version: '2.1.0',
        );

        final rtdbFailures = await _assertAllAdopted(
            ctx, 'sys-rtdb', _rtdbMethods, _cloudCoreRealPayloads);
        final driveFailures = await _assertAllAdopted(
            ctx, 'sys-drive', _driveMethods, _cloudCoreRealPayloads);
        expect(rtdbFailures, isEmpty);
        expect(driveFailures, isEmpty);
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
        expect(ctx.syscalls.sysBdmFallbackDiagnostics, isEmpty);
      });
    });

    test('canonical 별칭(cloud-core)으로 호출해도 동일하게 채택/fallback 된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'cloud-core',
          _realModuleSource('cloud-core', _cloudCoreRealPayloads),
          version: '2.1.0',
        );
        final res = await ctx.syscalls.ipcCall(
          'cloud-core',
          'sendMealCall',
          const {'schoolCode': 'b123', 'class': '1-1'},
        );
        expect(res, isA<Map>());
        expect(res['callId'], 'call-1');
        expect(ctx.builtinCalls, isEmpty);
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
      });
    });

    test('계약 위반 응답은 fallback — 저장 결과에 domain field 누락 / ok:true+error / ok:false', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'cloud-core',
          _realModuleSource('cloud-core', <String, String>{
            'saveTbpLink': '{"ok":true,"stub":false,"saved":true}',
            'updateTbpLink': '{"ok":true,"stub":false,"updated":true}',
            'deleteTbpLink': '{"ok":true,"stub":false,"id":"tbp-1"}',
            'set': '{"ok":true,"stub":false,"offlineCached":true,"queued":true,"error":"network"}',
            'remove': '{"ok":false,"staleSession":true,"status":0}',
          }),
          version: '2.1.0',
        );

        Future<Map<String, dynamic>> call(String service, String method) async {
          ctx.builtinCalls.clear();
          final res = await ctx.syscalls.ipcCall(service, method, const {});
          expect(_isBuiltinSentinel(res), isTrue,
              reason: '$service.$method must fall back to built-in L0');
          return ctx.syscalls.sysBdmFallbackDiagnostics
              .firstWhere((r) => r.method == method)
              .toJson();
        }

        expect((await call('sys-drive', 'saveTbpLink'))['reason'],
            BodockSysBdmFallbackReason.missingDomainField);
        expect((await call('sys-drive', 'updateTbpLink'))['reason'],
            BodockSysBdmFallbackReason.missingDomainField);
        expect((await call('sys-drive', 'deleteTbpLink'))['reason'],
            BodockSysBdmFallbackReason.missingDomainField);
        expect((await call('sys-rtdb', 'set'))['reason'],
            BodockSysBdmFallbackReason.errorEnvelope);
        expect((await call('sys-rtdb', 'remove'))['reason'],
            BodockSysBdmFallbackReason.okFalse);
      });
    });

    test('deleteTbpLink 는 deletedId 또는 removed:true 를 포함하면 채택된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'cloud-core',
          _realModuleSource('cloud-core', <String, String>{
            'deleteTbpLink': '{"ok":true,"stub":false,"deletedId":"tbp-1"}',
            'deleteTbpCascade': '{"ok":true,"stub":false,"removed":true}',
          }),
          version: '2.1.0',
        );
        final byId = await ctx.syscalls.ipcCall('sys-drive', 'deleteTbpLink', const {});
        expect(byId['deletedId'], 'tbp-1');
        final byFlag = await ctx.syscalls.ipcCall('sys-drive', 'deleteTbpCascade', const {});
        expect(byFlag['removed'], isTrue);
        expect(ctx.builtinCalls, isEmpty);
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
      });
    });

    test('오프라인 queued ack 은 error 키 없이(ok:true·queued·offlineCached) 반환하면 채택된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'cloud-core',
          _realModuleSource('cloud-core', <String, String>{
            'patch': '{"ok":true,"stub":false,"offlineCached":true,"queued":true,"reason":"network"}',
          }),
          version: '2.1.0',
        );
        final res = await ctx.syscalls.ipcCall('sys-rtdb', 'patch', const {});
        expect(_isBuiltinSentinel(res), isFalse);
        expect(res['queued'], isTrue);
        expect(res['offlineCached'], isTrue);
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
      });
    });
  });

  // =========================================================================
  // P0 ② neis (4 contracts)
  // =========================================================================
  group('BDK-R58 P0 neis 계약', () {
    test('스텁(v2.0.0) — 4개 메서드 전부 내장 L0 로 안전 fallback', () async {
      await _withCtx((ctx) async {
        await _installSysModule(ctx, 'neis', _neisStubSource);

        final failures = await _assertAllFallback(ctx, 'sys-neis', _neisMethods);
        expect(failures, isEmpty);

        expect(ctx.syscalls.sysBdmFallbackTotalCount, 4);
        final rows = ctx.syscalls.sysBdmFallbackDiagnostics;
        expect(rows.length, 4);
        expect(rows.every((r) => r.moduleId == 'neis'), isTrue);
        expect(
          rows.firstWhere((r) => r.method == 'getTimetable').reason,
          BodockSysBdmFallbackReason.genericEcho,
        );
        expect(
          rows.firstWhere((r) => r.method == 'getMonthMeals').reason,
          BodockSysBdmFallbackReason.genericEcho,
        );
        expect(
          rows.firstWhere((r) => r.method == 'getMeal').reason,
          BodockSysBdmFallbackReason.neisOriginUntrusted,
        );
        expect(
          rows.firstWhere((r) => r.method == 'getSchedule').reason,
          BodockSysBdmFallbackReason.neisOriginUntrusted,
        );
      });
    });

    test('실구현(stub:false) — 4개 도메인 응답 전부 오탐 없이 채택 + 진단 0', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'neis',
          _realModuleSource('neis', _neisRealPayloads),
          version: '2.1.0',
        );

        final failures =
            await _assertAllAdopted(ctx, 'sys-neis', _neisMethods, _neisRealPayloads);
        expect(failures, isEmpty);
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
        expect(ctx.syscalls.sysBdmFallbackDiagnostics, isEmpty);
      });
    });

    test('canonical 별칭(neis)으로 호출해도 동일하게 채택된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'neis',
          _realModuleSource('neis', _neisRealPayloads),
          version: '2.1.0',
        );
        final res = await ctx.syscalls.ipcCall('neis', 'getMeal', const {});
        expect(res['origin'], 'neis');
        expect(res['dishes'], isA<List>());
        expect(ctx.builtinCalls, isEmpty);
      });
    });

    test('INFO-200 정상 빈 응답(dishes/events 비어 있음)은 채택된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'neis',
          _realModuleSource('neis', <String, String>{
            'getMeal':
                '{"ok":true,"stub":false,"origin":"neis","resultCode":"INFO-200","dishes":[]}',
            'getSchedule':
                '{"ok":true,"stub":false,"origin":"neis","resultCode":"INFO-200","events":[]}',
            'getMonthMeals':
                '{"ok":true,"stub":false,"origin":"neis","resultCode":"INFO-200","meals":{},"days":[]}',
          }),
          version: '2.1.0',
        );
        for (final method in const ['getMeal', 'getSchedule', 'getMonthMeals']) {
          final res = await ctx.syscalls.ipcCall('sys-neis', method, const {});
          expect(_isBuiltinSentinel(res), isFalse, reason: '$method INFO-200 accepted');
          expect(res['resultCode'], 'INFO-200');
        }
        expect(ctx.builtinCalls, isEmpty);
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
      });
    });

    test('days 형태(getMonthMeals/getTimetable)와 교사 시간표 응답도 채택된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'neis',
          _realModuleSource('neis', <String, String>{
            'getMonthMeals':
                '{"ok":true,"stub":false,"origin":"neis","days":[{"ymd":"20261228","dishes":["현미밥"]}]}',
            'getTimetable':
                '{"ok":true,"stub":false,"origin":"comcigan","days":[[{"subject":"과학"}]],"weekday":1}',
          }),
          version: '2.1.0',
        );
        final month = await ctx.syscalls.ipcCall('sys-neis', 'getMonthMeals', const {});
        expect(month['days'], isA<List>());
        final tt = await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
        expect(tt['origin'], 'comcigan');
        expect(tt['days'], isA<List>());
        expect(ctx.builtinCalls, isEmpty);
      });
    });

    test('offline/fallback/누락 origin 응답은 내장 L0 로 fallback (회복탄력성)', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'neis',
          _realModuleSource('neis', <String, String>{
            'getMeal':
                '{"ok":true,"stub":false,"origin":"offline","dishes":["현미밥"]}',
            'getSchedule':
                '{"ok":true,"stub":false,"origin":"fallback","events":[{"title":"x"}]}',
            'getTimetable':
                '{"ok":true,"stub":false,"origin":"comcigan","periods":[]}',
            'getMonthMeals':
                '{"ok":true,"stub":false,"origin":"neis","meals":{},"days":[]}',
          }),
          version: '2.1.0',
        );
        // getTimetable has origin comcigan + periods list -> accepted even if empty
        final tt = await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
        expect(_isBuiltinSentinel(tt), isFalse);
        // The other three must fall back to the built-in L0 resilient handler.
        for (final method in const ['getMeal', 'getSchedule', 'getMonthMeals']) {
          ctx.builtinCalls.clear();
          final res = await ctx.syscalls.ipcCall('sys-neis', method, const {});
          expect(_isBuiltinSentinel(res), isTrue, reason: '$method must fall back');
        }
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 3);
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics
              .firstWhere((r) => r.method == 'getMeal')
              .reason,
          BodockSysBdmFallbackReason.neisOriginUntrusted,
        );
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics
              .firstWhere((r) => r.method == 'getSchedule')
              .reason,
          BodockSysBdmFallbackReason.neisOriginUntrusted,
        );
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics
              .firstWhere((r) => r.method == 'getMonthMeals')
              .reason,
          BodockSysBdmFallbackReason.neisEmptyPayload,
        );
      });
    });

    test('ok:false / error / ERROR- resultCode / stub:true 응답은 fallback + 사유 기록', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'neis',
          _realModuleSource('neis', <String, String>{
            'getMeal': '{"ok":false,"error":"neis_upstream_timeout","retryable":true}',
            'getSchedule':
                '{"ok":true,"stub":false,"origin":"neis","events":[],"error":"timeout"}',
            'getTimetable':
                '{"ok":true,"stub":false,"origin":"comcigan","resultCode":"ERROR-500","periods":[{"subject":"수학"}]}',
            'getMonthMeals':
                '{"ok":true,"stub":true,"origin":"neis","meals":{"20261228":{"dishes":["현미밥"]}}}',
          }),
          version: '2.1.0',
        );
        for (final method in _neisMethods) {
          ctx.builtinCalls.clear();
          final res = await ctx.syscalls.ipcCall('sys-neis', method, const {});
          expect(_isBuiltinSentinel(res), isTrue, reason: '$method must fall back');
        }
        final byMethod = <String, String>{
          for (final r in ctx.syscalls.sysBdmFallbackDiagnostics)
            r.method: r.reason,
        };
        expect(byMethod['getMeal'], BodockSysBdmFallbackReason.okFalse);
        expect(byMethod['getSchedule'], BodockSysBdmFallbackReason.errorEnvelope);
        expect(byMethod['getTimetable'], BodockSysBdmFallbackReason.errorResultCode);
        expect(byMethod['getMonthMeals'], BodockSysBdmFallbackReason.stubFlag);
      });
    });
  });

  // =========================================================================
  // P0 ③ auth (8 contracts)
  // =========================================================================
  group('BDK-R58 P0 auth 계약', () {
    test('스텁(v2.0.0) — 8개 메서드 전부 내장 L0 로 안전 fallback', () async {
      await _withCtx((ctx) async {
        await _installSysModule(ctx, 'auth', _authStubSource);

        final failures = await _assertAllFallback(ctx, 'sys-auth', _authMethods);
        expect(failures, isEmpty);

        expect(ctx.syscalls.sysBdmFallbackTotalCount, 8);
        final rows = ctx.syscalls.sysBdmFallbackDiagnostics;
        expect(rows.length, 8);
        expect(rows.every((r) => r.moduleId == 'auth'), isTrue);
        expect(
          rows.firstWhere((r) => r.method == 'getSession').reason,
          BodockSysBdmFallbackReason.nullPlaceholder,
        );
        expect(
          rows.firstWhere((r) => r.method == 'setSession').reason,
          BodockSysBdmFallbackReason.genericEcho,
        );
      });
    });

    test('실구현(stub:false) — 8개 도메인 응답 전부 오탐 없이 채택 + 진단 0', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'auth',
          _realModuleSource('auth', _authRealPayloads),
          version: '2.1.0',
        );

        final failures =
            await _assertAllAdopted(ctx, 'sys-auth', _authMethods, _authRealPayloads);
        expect(failures, isEmpty);
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
        expect(ctx.syscalls.sysBdmFallbackDiagnostics, isEmpty);
      });
    });

    test('getSession 로그아웃/만료 응답(session:null)은 도메인 키가 있으므로 채택된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'auth',
          _realModuleSource('auth', <String, String>{
            'getSession':
                '{"ok":true,"stub":false,"authenticated":false,"expired":false,"session":null}',
            'logout': '{"ok":true,"stub":false,"authenticated":false}',
          }),
          version: '2.1.0',
        );
        final session = await ctx.syscalls.ipcCall('sys-auth', 'getSession', const {});
        expect(_isBuiltinSentinel(session), isFalse,
            reason: 'authenticated/session keys are domain data, not a placeholder');
        expect(session['authenticated'], isFalse);
        expect(session.containsKey('session'), isTrue);
        final logout = await ctx.syscalls.ipcCall('sys-auth', 'logout', const {});
        expect(logout['authenticated'], isFalse);
        expect(ctx.builtinCalls, isEmpty);
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
      });
    });

    test('사용자 취소(success:false + cancelled:true, error 없음)는 채택 · error 키가 있으면 fallback', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'auth',
          _realModuleSource('auth', <String, String>{
            'startTeacherGoogleLogin':
                '{"ok":true,"stub":false,"success":false,"cancelled":true}',
            'encodeOtp': '{"ok":false,"error":"otp_encode_failed"}',
          }),
          version: '2.1.0',
        );
        final cancelled = await ctx.syscalls.ipcCall(
            'sys-auth', 'startTeacherGoogleLogin', const {});
        expect(_isBuiltinSentinel(cancelled), isFalse);
        expect(cancelled['cancelled'], isTrue);
        expect(cancelled['success'], isFalse);

        ctx.builtinCalls.clear();
        final failed = await ctx.syscalls.ipcCall('sys-auth', 'encodeOtp', const {});
        expect(_isBuiltinSentinel(failed), isTrue);
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics.single.reason,
          BodockSysBdmFallbackReason.okFalse,
        );
      });
    });

    test('stub:true 는 도메인 키가 있어도 fallback 된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'auth',
          _realModuleSource('auth', <String, String>{
            'getSession':
                '{"ok":true,"stub":true,"authenticated":true,"session":{"uid":"u1"}}',
          }),
          version: '2.1.0',
        );
        final res = await ctx.syscalls.ipcCall('sys-auth', 'getSession', const {});
        expect(_isBuiltinSentinel(res), isTrue);
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics.single.reason,
          BodockSysBdmFallbackReason.stubFlag,
        );
      });
    });
  });

  // =========================================================================
  // P0 ④ school (4 contracts)
  // =========================================================================
  group('BDK-R58 P0 school 계약', () {
    test('스텁(v2.0.0) — 4개 메서드 전부 내장 L0 로 안전 fallback', () async {
      await _withCtx((ctx) async {
        await _installSysModule(ctx, 'school', _schoolStubSource);

        final failures = await _assertAllFallback(ctx, 'sys-school', _schoolMethods);
        expect(failures, isEmpty);

        expect(ctx.syscalls.sysBdmFallbackTotalCount, 4);
        final rows = ctx.syscalls.sysBdmFallbackDiagnostics;
        expect(rows.length, 4);
        expect(rows.every((r) => r.moduleId == 'school'), isTrue);
        expect(
          rows.firstWhere((r) => r.method == 'getProfile').reason,
          BodockSysBdmFallbackReason.nullPlaceholder,
        );
        expect(
          rows.firstWhere((r) => r.method == 'lookupSchool').reason,
          BodockSysBdmFallbackReason.genericEcho,
        );
      });
    });

    test('실구현(stub:false) — 4개 도메인 응답 전부 오탐 없이 채택 + 진단 0', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'school',
          _realModuleSource('school', _schoolRealPayloads),
          version: '2.1.0',
        );

        final failures = await _assertAllAdopted(
            ctx, 'sys-school', _schoolMethods, _schoolRealPayloads);
        expect(failures, isEmpty);
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
        expect(ctx.syscalls.sysBdmFallbackDiagnostics, isEmpty);
      });
    });

    test('lookupSchool 미발견 응답(found:false, error 없음)은 채택 · error 키가 있으면 fallback', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'school',
          _realModuleSource('school', <String, String>{
            'lookupSchool':
                '{"ok":true,"stub":false,"found":false,"schoolId":"","comciganCode":0}',
            'getBellSchedule': '{"ok":false,"error":"school_not_configured"}',
          }),
          version: '2.1.0',
        );
        final notFound =
            await ctx.syscalls.ipcCall('sys-school', 'lookupSchool', const {});
        expect(_isBuiltinSentinel(notFound), isFalse);
        expect(notFound['found'], isFalse);

        ctx.builtinCalls.clear();
        final failed =
            await ctx.syscalls.ipcCall('sys-school', 'getBellSchedule', const {});
        expect(_isBuiltinSentinel(failed), isTrue);
        expect(ctx.syscalls.sysBdmFallbackDiagnostics.single.reason,
            BodockSysBdmFallbackReason.okFalse);
      });
    });

    test('빈 에코/ null placeholder({ok:true}, {ok:true,value:null})는 fallback 된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'school',
          _realModuleSource('school', <String, String>{
            'setProfile': '{"ok":true}',
            'getProfile': '{"ok":true,"value":null}',
          }),
          version: '2.1.0',
        );
        final echo = await ctx.syscalls.ipcCall('sys-school', 'setProfile', const {});
        expect(_isBuiltinSentinel(echo), isTrue);
        final placeholder =
            await ctx.syscalls.ipcCall('sys-school', 'getProfile', const {});
        expect(_isBuiltinSentinel(placeholder), isTrue);
        final byMethod = <String, String>{
          for (final r in ctx.syscalls.sysBdmFallbackDiagnostics)
            r.method: r.reason,
        };
        expect(byMethod['setProfile'], BodockSysBdmFallbackReason.genericEcho);
        expect(byMethod['getProfile'], BodockSysBdmFallbackReason.nullPlaceholder);
      });
    });
  });

  // =========================================================================
  // BDK-R58-01 fallback diagnostics telemetry
  // =========================================================================
  group('BDK-R58-01 fallback 진단 텔레메트리', () {
    test('같은 (moduleId, method, reason) 반복 fallback 은 한 행에 count 누적 (중복 행 0)', () async {
      await _withCtx((ctx) async {
        await _installSysModule(ctx, 'neis', _neisStubSource);

        ctx.clock.value = DateTime.utc(2026, 12, 28, 3, 0, 1);
        await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
        ctx.clock.value = DateTime.utc(2026, 12, 28, 3, 0, 5);
        await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
        ctx.clock.value = DateTime.utc(2026, 12, 28, 3, 0, 9);
        await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});

        expect(ctx.syscalls.sysBdmFallbackTotalCount, 3);
        final rows = ctx.syscalls.sysBdmFallbackDiagnostics;
        expect(rows.length, 1);
        expect(rows.single.moduleId, 'neis');
        expect(rows.single.method, 'getTimetable');
        expect(rows.single.reason, BodockSysBdmFallbackReason.genericEcho);
        expect(rows.single.count, 3);
        expect(rows.single.firstSeenUtc, '2026-12-28T03:00:01.000Z');
        expect(rows.single.lastSeenUtc, '2026-12-28T03:00:09.000Z');

        // 중복 없는 로그: 같은 키는 첫 관측 1회만 debugPrint 된다.
        final matchingLogs = ctx.logs
            .where((l) => l.contains('.sys.BDM "neis.getTimetable"'))
            .toList();
        expect(matchingLogs.length, 1);
        expect(matchingLogs.single, contains('generic_echo'));
      });
    });

    test('reason 이 다르면 별도 행으로 구분된다 (generic_echo / null_placeholder / ok_false)', () async {
      await _withCtx((ctx) async {
        await _installSysModule(ctx, 'neis', _neisStubSource);
        await _installSysModule(ctx, 'auth', _authStubSource);
        await _installSysModule(ctx, 'cloud-core', _cloudCoreStubSource);
        await _installSysModule(ctx, 'school', _schoolStubSource);

        await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
        await ctx.syscalls.ipcCall('sys-auth', 'getSession', const {});
        await ctx.syscalls.ipcCall('sys-drive', 'listFiles', const {});
        await ctx.syscalls.ipcCall('sys-school', 'getProfile', const {});

        expect(ctx.syscalls.sysBdmFallbackTotalCount, 4);
        final triples = ctx.syscalls.sysBdmFallbackDiagnostics
            .map((r) => '${r.moduleId}/${r.method}/${r.reason}')
            .toSet();
        expect(triples, <String>{
          'neis/getTimetable/${BodockSysBdmFallbackReason.genericEcho}',
          'auth/getSession/${BodockSysBdmFallbackReason.nullPlaceholder}',
          'cloud-core/listFiles/${BodockSysBdmFallbackReason.okFalse}',
          'school/getProfile/${BodockSysBdmFallbackReason.nullPlaceholder}',
        });
      });
    });

    test('스냅샷은 moduleId·method·reason·count·UTC 시각만 포함 — 응답 본문·토큰·시크릿 0', () async {
      await _withCtx((ctx) async {
        const marker = 'SECRET_TOKEN_MARKER_9f2';
        await _installSysModule(ctx, 'auth', '''
Future<String> getVersion() async => '2.0.0';
Future<String> handleIpc(String method, String payloadJson) async {
  if (method == 'getSession') {
    return '{"ok":false,"error":"Bearer $marker","session":{"accessToken":"$marker"}}';
  }
  if (method == 'setSession') {
    throw StateError('$marker');
  }
  if (method == 'logout') {
    return '{"ok":true,"module":"auth","method":"' + method + '","kstDate":"20261228"}';
  }
  return '{"ok":true,"value":null}';
}
''');

        final s1 = await ctx.syscalls.ipcCall('sys-auth', 'getSession', const {});
        final s2 = await ctx.syscalls.ipcCall('sys-auth', 'setSession', const {});
        final s3 = await ctx.syscalls.ipcCall('sys-auth', 'logout', const {});
        expect(_isBuiltinSentinel(s1), isTrue);
        expect(_isBuiltinSentinel(s2), isTrue);
        expect(_isBuiltinSentinel(s3), isTrue);

        final snapshot = ctx.syscalls.sysBdmFallbackDiagnosticsSnapshot();
        final snapshotJson = jsonEncode(snapshot);
        expect(snapshotJson, isNot(contains(marker)));
        expect(snapshot['total'], 3);
        expect(snapshot['dropped'], 0);
        final rows = snapshot['rows'] as List;
        expect(rows.length, 3);
        for (final row in rows) {
          expect(
            (row as Map).keys.toSet(),
            <String>{
              'moduleId',
              'method',
              'reason',
              'count',
              'firstSeenUtc',
              'lastSeenUtc',
            },
          );
        }
        final byMethod = <String, String>{
          for (final row in rows) (row as Map)['method'] as String: row['reason'] as String,
        };
        expect(byMethod['getSession'], BodockSysBdmFallbackReason.okFalse);
        // dart_eval async throw escapes executeFunction and is caught in ipcCall.
        expect(byMethod['setSession'], BodockSysBdmFallbackReason.moduleException);
        expect(byMethod['logout'], BodockSysBdmFallbackReason.genericEcho);

        // 예외 문자열·응답 본문은 debugPrint 로그에도 남지 않는다.
        final joinedLogs = ctx.logs.join('\n');
        expect(joinedLogs, isNot(contains(marker)));
        expect(joinedLogs, contains('module_exception'));
      });
    });

    test('handleIpc 진입점 실패(module_exec_error)도 사유 코드만 기록된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(ctx, 'school', '''
Future<String> getVersion() async => '2.0.0';
''');
        final res =
            await ctx.syscalls.ipcCall('sys-school', 'getProfile', const {});
        expect(_isBuiltinSentinel(res), isTrue);
        final row = ctx.syscalls.sysBdmFallbackDiagnostics.single;
        expect(row.moduleId, 'school');
        expect(row.method, 'getProfile');
        expect(row.reason, BodockSysBdmFallbackReason.moduleExecError);
      });
    });

    test('resetSysBdmFallbackDiagnostics 는 행과 카운터를 초기화한다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(ctx, 'neis', _neisStubSource);
        await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
        await ctx.syscalls.ipcCall('sys-neis', 'getMeal', const {});
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 2);
        expect(ctx.syscalls.sysBdmFallbackDiagnostics.length, 2);

        ctx.syscalls.resetSysBdmFallbackDiagnostics();
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
        expect(ctx.syscalls.sysBdmFallbackDroppedCount, 0);
        expect(ctx.syscalls.sysBdmFallbackDiagnostics, isEmpty);
        expect(
          ctx.syscalls.sysBdmFallbackDiagnosticsSnapshot(),
          <String, dynamic>{'total': 0, 'dropped': 0, 'rows': <dynamic>[]},
        );

        // 초기화 후 다시 채워지고 첫 관측 로그도 다시 1회 출력된다.
        ctx.logs.clear();
        await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
        expect(ctx.syscalls.sysBdmFallbackDiagnostics.single.count, 1);
        expect(ctx.logs.any((l) => l.contains('.sys.BDM "neis.getTimetable"')), isTrue);
      });
    });

    test('진단 행은 64개 상한 — 초과 이벤트는 dropped 로만 집계된다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(ctx, 'neis', _plainEchoSource('neis'));
        expect(BodockSyscalls.maxSysBdmFallbackDiagnosticRows, 64);

        for (var i = 0; i < 70; i++) {
          await ctx.syscalls.ipcCall('sys-neis', 'method$i', const {});
        }
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 70);
        expect(ctx.syscalls.sysBdmFallbackDiagnostics.length, 64);
        expect(ctx.syscalls.sysBdmFallbackDroppedCount, 6);

        // 기존 행의 반복은 dropped 없이 count 만 증가한다.
        await ctx.syscalls.ipcCall('sys-neis', 'method0', const {});
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 71);
        expect(ctx.syscalls.sysBdmFallbackDroppedCount, 6);
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics
              .firstWhere((r) => r.method == 'method0')
              .count,
          2,
        );
      });
    });

    test('Priority 1 Bridge 레거시 채널의 스텁 응답도 같은 진단표에 기록된다', () async {
      await _withCtx((ctx) async {
        ctx.bridge.registerIpc(
          'neis.getMeal',
          (_) => '{"ok":true,"module":"neis","method":"getMeal","kstDate":"20261228"}',
        );
        final res = await ctx.syscalls.ipcCall('sys-neis', 'getMeal', const {});
        expect(_isBuiltinSentinel(res), isTrue);

        expect(ctx.syscalls.sysBdmFallbackTotalCount, 1);
        final row = ctx.syscalls.sysBdmFallbackDiagnostics.single;
        expect(row.moduleId, 'neis');
        expect(row.method, 'getMeal');
        expect(row.reason, BodockSysBdmFallbackReason.genericEcho);
        expect(row.count, 1);
      });
    });

    test('Bridge 호출 중 예외는 bridge_exception 으로만 기록되고 예외 본문은 남지 않는다', () async {
      await _withCtx((ctx) async {
        ctx.bridge.registerIpc('auth.getSession', (_) => '{"ok":true}');
        final res = await ctx.syscalls.ipcCall(
          'sys-auth',
          'getSession',
          <String, dynamic>{'bad': Object()},
        );
        expect(_isBuiltinSentinel(res), isTrue);

        final row = ctx.syscalls.sysBdmFallbackDiagnostics.single;
        expect(row.moduleId, 'auth');
        expect(row.method, 'getSession');
        expect(row.reason, BodockSysBdmFallbackReason.bridgeException);
        expect(ctx.logs.join('\n'), isNot(contains('Instance of')));
      });
    });

    test('실구현 채택 응답은 진단표를 오염시키지 않는다 (fallback 0)', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'neis',
          _realModuleSource('neis', _neisRealPayloads),
          version: '2.1.0',
        );
        await _installSysModule(
          ctx,
          'auth',
          _realModuleSource('auth', _authRealPayloads),
          version: '2.1.0',
        );
        await _installSysModule(
          ctx,
          'school',
          _realModuleSource('school', _schoolRealPayloads),
          version: '2.1.0',
        );
        await _installSysModule(
          ctx,
          'cloud-core',
          _realModuleSource('cloud-core', _cloudCoreRealPayloads),
          version: '2.1.0',
        );
        for (final m in _neisMethods) {
          await ctx.syscalls.ipcCall('sys-neis', m, const {});
        }
        for (final m in _authMethods) {
          await ctx.syscalls.ipcCall('sys-auth', m, const {});
        }
        for (final m in _schoolMethods) {
          await ctx.syscalls.ipcCall('sys-school', m, const {});
        }
        for (final m in _rtdbMethods) {
          await ctx.syscalls.ipcCall('sys-rtdb', m, const {});
        }
        for (final m in _driveMethods) {
          await ctx.syscalls.ipcCall('sys-drive', m, const {});
        }
        expect(ctx.syscalls.sysBdmFallbackTotalCount, 0);
        expect(ctx.syscalls.sysBdmFallbackDiagnostics, isEmpty);
        expect(ctx.builtinCalls, isEmpty);
      });
    });
  });

  // =========================================================================
  // Contract coverage anti-drift
  // =========================================================================
  group('BDK-R58 P0 계약 커버리지 일관성', () {
    test('P0 4개 모듈 47개 메서드 계약이 빠짐없이 정의되어 있다', () {
      expect(_rtdbMethods.length, 13);
      expect(_driveMethods.length, 18);
      expect(_neisMethods.length, 4);
      expect(_authMethods.length, 8);
      expect(_schoolMethods.length, 4);

      final allCloud = <String>{..._rtdbMethods, ..._driveMethods};
      expect(allCloud.length, 31);
      expect(_cloudCoreRealPayloads.keys.toSet(), allCloud);
      expect(_neisRealPayloads.keys.toSet(), _neisMethods.toSet());
      expect(_authRealPayloads.keys.toSet(), _authMethods.toSet());
      expect(_schoolRealPayloads.keys.toSet(), _schoolMethods.toSet());

      final total =
          31 + _neisMethods.length + _authMethods.length + _schoolMethods.length;
      expect(total, 47);

      // Every real payload is valid JSON carrying explicit stub:false.
      for (final payload in <String>[
        ..._cloudCoreRealPayloads.values,
        ..._neisRealPayloads.values,
        ..._authRealPayloads.values,
        ..._schoolRealPayloads.values,
      ]) {
        final decoded = jsonDecode(payload) as Map<String, dynamic>;
        expect(decoded['stub'], isFalse, reason: payload);
      }
    });

    test('P0 4개 모듈은 BodockModuleIds.systemModules 에 모두 존재한다', () {
      for (final id in const ['cloud-core', 'neis', 'auth', 'school']) {
        expect(BodockModuleIds.systemModules, contains(id));
      }
      expect(BodockModuleIds.aliasesFor('sys-rtdb'), contains('cloud-core'));
      expect(BodockModuleIds.aliasesFor('sys-drive'), contains('cloud-core'));
      expect(BodockModuleIds.aliasesFor('sys-neis'), contains('neis'));
      expect(BodockModuleIds.aliasesFor('sys-auth'), contains('auth'));
      expect(BodockModuleIds.aliasesFor('sys-school'), contains('school'));
    });
  });
}
