// TRACK82 / BDK-R59 BEFORE→AFTER behavior reproduction (R58-era public API only)
//
// This file intentionally uses ONLY APIs that exist in the R58 baseline, so it
// compiles against R58 and fails there on *behavior*:
//
//   * BDK-R59-02  auth/timetable non-Map payloads were adopted instead of
//                 falling back to built-in L0.
//   * BDK-R59-03  corrupt KV session reported authenticated:true; decodeOtp
//                 threw on a non-6-digit code; empty `idToken` masked `auth`.
//   * BDK-R59-04  bridge fallback returned {ok:true, note:<raw exception>}.
//   * BDK-R59-05  cloud-core drive methods echoed instead of routing to
//                 sys-drive; listFiles surfaced files: [].
//
// The R59 timeout suite (BDK-R59-01) needs the new `evcIpcTimeout` parameter
// and lives in `bodock_r59_p0_sysmod_hardening_test.dart`.
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter/services.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

class _Ctx {
  _Ctx({
    required this.abStore,
    required this.bridge,
    required this.evc,
    required this.syscalls,
    required this.tmpDir,
    required this.builtinCalls,
  });

  final BodockAbSlotStore abStore;
  final BodockRootBridge bridge;
  final BodockEvcRuntime evc;
  final BodockSyscalls syscalls;
  final Directory tmpDir;
  final List<String> builtinCalls;
}

Future<_Ctx> _createCtx() async {
  final tmpDir = await Directory.systemTemp.createTemp('bodock_r59_repro_');
  final abStore = BodockAbSlotStore(tmpDir);
  await abStore.init();
  final bridge = BodockRootBridge();
  await bridge.init();
  final evc = BodockEvcRuntime(abStore: abStore, bridge: bridge);
  final syscalls = BodockSyscalls(evcRuntime: evc);
  final builtinCalls = <String>[];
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
  );
}

Future<void> _disposeCtx(_Ctx ctx) async {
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

Future<void> _installSysModule(_Ctx ctx, String moduleId, String source) async {
  final bytes = _compileSysBdm(moduleId: moduleId, source: source);
  await ctx.abStore.silentAbUpdate(
    moduleId: moduleId,
    tier: 'system',
    version: '2.1.0',
    encryptedBytes: bytes,
  );
}

bool _isBuiltinSentinel(dynamic res) => res is Map && res['builtin'] == true;

/// Host-mode manager with the real `_handleEvcFallbackIpc` bridge fallback
/// wired by `initialize()` (path_provider mocked to a temp support dir).
Future<(BodockModuleManager, BodockEvcRuntime, Directory)> _initManager({
  BodockHostMode hostMode = BodockHostMode.bodockHost,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final tmpDir = await Directory.systemTemp.createTemp('bodock_r59_repro_mgr_');
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async => tmpDir.path);
  final manager = BodockModuleManager(hostMode: hostMode);
  manager.syscalls.httpClientOverride =
      MockClient((request) async => http.Response('{"ok":true}', 200));
  await manager.initialize();
  final rt = manager.evcRuntime!;
  return (manager, rt, tmpDir);
}

Future<void> _disposeManager(
  (BodockModuleManager, BodockEvcRuntime, Directory) ctx,
) async {
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, null);
  ctx.$1.dispose();
  await ctx.$2.bridge.dispose();
  if (await ctx.$3.exists()) {
    await ctx.$3.delete(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R59 behavior repro (R58 baseline fails on behavior)', () {
    test('BDK-R59-02: auth 모듈의 비-Map 응답은 non_map_response 로 L0 폴백해야 한다', () async {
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
        expect(_isBuiltinSentinel(res), isTrue,
            reason: 'non-Map auth response was adopted: $res');
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics.first.reason,
          'non_map_response',
        );
      });
    });

    test('BDK-R59-02: timetable 모듈의 배열 응답은 L0 폴백해야 한다', () async {
      await _withCtx((ctx) async {
        await _installSysModule(
          ctx,
          'timetable',
          '''
Future<String> getVersion() async => '2.1.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return '[{"period":1}]';
}
''',
        );
        final res = await ctx.syscalls.ipcCall(
          'sys-timetable',
          'getTimetable',
          const {},
        );
        expect(_isBuiltinSentinel(res), isTrue,
            reason: 'non-Map timetable response was adopted: $res');
        expect(
          ctx.syscalls.sysBdmFallbackDiagnostics.first.reason,
          'non_map_response',
        );
      });
    });

    test('BDK-R59-03: 손상된 KV 세션(문자열)은 authenticated=false · session=null', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_kv_sys-auth_session_v1': jsonEncode('corrupt-session'),
      });
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      final res = await manager.syscalls.ipcCall('sys-auth', 'getSession', {});
      expect((res as Map)['authenticated'], isFalse);
      expect(res['session'], isNull);
    });

    test('BDK-R59-03: decodeOtp 는 6자리가 아니면 throw 대신 ok:false/invalid_params', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      final res = await manager.syscalls.ipcCall(
        'sys-auth',
        'decodeOtp',
        <String, dynamic>{'code': '123'},
      );
      expect(res, <String, dynamic>{'ok': false, 'error': 'invalid_params'});
    });

    test('BDK-R59-03: 빈 idToken 이 유효한 auth 토큰을 가리지 않는다', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final tmpDir =
          await Directory.systemTemp.createTemp('bodock_r59_repro_tok_');
      final evc = BodockEvcRuntime(
        abStore: BodockAbSlotStore(tmpDir),
        bridge: BodockRootBridge(),
      );
      addTearDown(() async {
        await evc.bridge.dispose();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final urls = <Uri>[];
      final manager = BodockModuleManager()..attachEvcRuntime(evc);
      addTearDown(manager.dispose);
      manager.syscalls.httpClientOverride = MockClient((request) async {
        urls.add(request.url);
        return http.Response('{"ok":true}', 200);
      });
      await manager.syscalls.ipcCall('sys-rtdb', 'get', {
        'path': 'probe/repro',
        'idToken': '',
        'auth': 'tok_auth_99',
      });
      expect(urls, isNotEmpty);
      expect(urls.last.queryParameters['auth'], 'tok_auth_99');
    });

    test('BDK-R59-04: 브리지 폴백 L0 예외는 ok:false / ipc_dispatch_failed', () async {
      final ctx = await _initManager(hostMode: BodockHostMode.standalone);
      addTearDown(() => _disposeManager(ctx));
      final raw = await ctx.$2.bridge.invokeBridge(
        'ipc.call',
        jsonEncode(<String, dynamic>{
          'channel': 'auth.getSession',
          'payload': <String, dynamic>{},
        }),
        callerTier: BodockTier.first,
        callerModuleId: 'probe',
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded['ok'], isFalse, reason: 'got: $raw');
      expect(decoded['error'], 'ipc_dispatch_failed');
      expect(decoded.containsKey('note'), isFalse);
    });

    test('BDK-R59-05: cloud-core.saveTbpLink 는 sys-drive L0 로 라우팅된다', () async {
      final ctx = await _initManager();
      addTearDown(() => _disposeManager(ctx));
      final raw = await ctx.$2.bridge.invokeBridge(
        'ipc.call',
        jsonEncode(<String, dynamic>{
          'channel': 'cloud-core.saveTbpLink',
          'payload': <String, dynamic>{
            'title': 'R59 repro',
            'url': 'https://example.com/r59-repro',
          },
        }),
        callerTier: BodockTier.first,
        callerModuleId: 'probe',
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final data = decoded['data'] as Map<String, dynamic>;
      expect(data.containsKey('service'), isFalse,
          reason: 'cloud-core.saveTbpLink echoed the sys-rtdb default: $raw');
      expect(data['ok'], isTrue);
      expect(
        ((data['file'] as Map)['tbpUrl']),
        'https://example.com/r59-repro',
      );
    });

    test('BDK-R59-05: cloud-core.listFiles 상단 files 가 실제 파일 목록을 담는다', () async {
      final ctx = await _initManager();
      addTearDown(() => _disposeManager(ctx));
      await ctx.$1.syscalls.ipcCall(
        'sys-drive',
        'saveTbpLink',
        <String, dynamic>{
          'title': '목록',
          'url': 'https://example.com/r59-repro',
        },
      );
      final raw = await ctx.$2.bridge.invokeBridge(
        'ipc.call',
        jsonEncode(<String, dynamic>{
          'channel': 'cloud-core.listFiles',
          'payload': <String, dynamic>{'folder': 'bst-save'},
        }),
        callerTier: BodockTier.first,
        callerModuleId: 'probe',
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final files = decoded['files'] as List<dynamic>;
      expect(files, isNotEmpty, reason: 'top-level files was empty: $raw');
    });
  });
}
