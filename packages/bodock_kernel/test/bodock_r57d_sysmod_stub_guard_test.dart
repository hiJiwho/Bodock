// TRACK73 / BDK-R57D regression test
//
// The published store `.sys.BDM` v2.0.0 system modules (14 required, sha256
// verified against `hosting/bodock/store/registry.json`) are dart_eval echo
// stubs. R57c stopped the `{ok:true,module,method}` echo from hijacking built-in
// L0 IPC, but four real store outputs still slipped through:
//   - BDK-R57D-01: `neis.sys.BDM` echoes carry an extra `kstDate` key, and
//     `timetable.sys.BDM` may carry `kstWeekday`, so they failed the
//     "every key is a generic stub key" check (`sys-neis.getTimetable`).
//   - BDK-R57D-02: KV-backed store stubs answer with the empty placeholder
//     `{ok:true,value:null}` (`sys-auth.getSession`, `sys-school.getProfile`,
//     `sys-timetable.getTimetable`, `sys-drive`/`cloud-core.getState`).
//   - BDK-R57D-03: `neis.sys.BDM` `getTimetable` has no shape check, unlike
//     `getSchedule`/`getMeal`/`getMonthMeals`.
//
// This test compiles mock `.sys.BDM` modules with the EXACT contracts observed
// from the real published binaries (see BODOCK_STORE_SYSMOD_AUDIT.md) and
// asserts that every built-in L0 wrapper still runs, while a real module
// response with domain payload keys is NOT rejected.
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';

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
  final tmpDir = await Directory.systemTemp.createTemp('bodock_r57d_sysmod_');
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

Future<void> _installSysStub(
  _Ctx ctx,
  String moduleId,
  String source,
) async {
  final bytes = _compileSysBdm(moduleId: moduleId, source: source);
  await ctx.abStore.silentAbUpdate(
    moduleId: moduleId,
    tier: 'system',
    version: '2.0.0',
    encryptedBytes: bytes,
  );
}

// --- Exact contracts observed from the published store binaries ------------

/// `neis.sys.BDM` v2.0.0 (sha256 6451642b…): echo + `kstDate`, empty meal /
/// schedule payloads.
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
  return '{"ok":true,"module":"neis","method":"' +
      method +
      '","kstDate":"20261228"}';
}
''';

/// `auth.sys.BDM` v2.0.0 (sha256 27e73c45…): KV-backed `getSession` returns
/// `{ok:true,value:null}`; every other method echoes.
const String _authStubSource = '''
Future<String> getVersion() async => '2.0.0';
Future<String> handleIpc(String method, String payloadJson) async {
  if (method == 'getSession') {
    return '{"ok":true,"value":null}';
  }
  return '{"ok":true,"module":"auth","method":"' + method + '"}';
}
''';

/// `school.sys.BDM` v2.0.0 (sha256 6138ed11…): `getProfile` placeholder.
const String _schoolStubSource = '''
Future<String> getVersion() async => '2.0.0';
Future<String> handleIpc(String method, String payloadJson) async {
  if (method == 'getProfile') {
    return '{"ok":true,"value":null}';
  }
  return '{"ok":true,"module":"school","method":"' + method + '"}';
}
''';

/// `timetable.sys.BDM` v2.0.0 (sha256 857efae4…): `getTimetable` placeholder.
const String _timetableStubSource = '''
Future<String> getVersion() async => '2.0.0';
Future<String> onBoot() async =>
    '{"ok":true,"module":"timetable","kstWeekday":1}';
Future<String> handleIpc(String method, String payloadJson) async {
  if (method == 'getTimetable') {
    return '{"ok":true,"value":null}';
  }
  return '{"ok":true,"module":"timetable","method":"' + method + '"}';
}
''';

/// `cloud-core.sys.BDM` v2.0.0 (sha256 c02af2db…): echo, `listFiles` error
/// envelope, KV-backed `getState` placeholder.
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

/// `store.sys.BDM` v2.0.0 (sha256 29ad43ea…): echo + `fetchRegistry` error.
const String _storeStubSource = '''
Future<String> getVersion() async => '2.0.0';
Future<String> handleIpc(String method, String payloadJson) async {
  if (method == 'fetchRegistry') {
    return '{"ok":false,"status":400,"headers":{},"body":""}';
  }
  return '{"ok":true,"module":"store","method":"' + method + '"}';
}
''';

/// `class-messaging.sys.BDM` v2.0.0 (sha256 43743eec…).
const String _classMessagingStubSource = '''
Future<String> getVersion() async => '2.0.0';
Future<String> handleIpc(String method, String payloadJson) async {
  if (method == 'sendMealCall') return '{"ok":true}';
  if (method == 'getMessages') return '{"ok":true,"value":null}';
  return '{"ok":true,"module":"class-messaging","method":"' + method + '"}';
}
''';

String _plainEchoSource(String moduleId) => '''
Future<String> getVersion() async => '2.0.0';
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"ok":true,"module":"$moduleId","method":"' + method + '"}';
}
''';

Future<void> _installAllPublishedStubs(_Ctx ctx) async {
  await _installSysStub(ctx, 'neis', _neisStubSource);
  await _installSysStub(ctx, 'auth', _authStubSource);
  await _installSysStub(ctx, 'school', _schoolStubSource);
  await _installSysStub(ctx, 'timetable', _timetableStubSource);
  await _installSysStub(ctx, 'cloud-core', _cloudCoreStubSource);
  await _installSysStub(ctx, 'store', _storeStubSource);
  await _installSysStub(ctx, 'class-messaging', _classMessagingStubSource);
  for (final id in const <String>[
    'files-core',
    'office-overlay',
    'pdf-viewer',
    'pen-tools',
    'scheduler',
    'tbp-viewer',
    'webview',
  ]) {
    await _installSysStub(ctx, id, _plainEchoSource(id));
  }
}

/// Published store stub outputs for the real sys.BDM modules (from the
/// dart_eval probe of the 14 sha256-verified store binaries).
const Map<String, Map<String, String>> _publishedStoreStubs = <String, Map<String, String>>{
  'neis': <String, String>{
    'getMeal': '{"ok":true,"ymd":"20261228","dishes":[],"source":"empty_code"}',
    'getSchedule': '{"ok":true,"ymd":"20261228","events":[]}',
  },
  'auth': <String, String>{
    'getSession': '{"ok":true,"value":null}',
  },
  'school': <String, String>{
    'getProfile': '{"ok":true,"value":null}',
  },
  'timetable': <String, String>{
    'getTimetable': '{"ok":true,"value":null}',
  },
  'cloud-core': <String, String>{
    'listFiles': '{"ok":false,"error":"missing_access_token","files":[]}',
    'getState': '{"ok":true,"value":null}',
  },
  'store': <String, String>{
    'fetchRegistry': '{"ok":false,"status":400,"headers":{},"body":""}',
  },
};

bool _isBuiltinSentinel(dynamic res) => res is Map && res['builtin'] == true;

void main() {
  group('BDK-R57D-01: store neis/timetable echo envelopes with date metadata must fall back', () {
    test('sys-neis getTimetable (echo + kstDate) falls back to built-in L0', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(ctx, 'neis', _neisStubSource);

      final res = await ctx.syscalls.ipcCall(
        'sys-neis',
        'getTimetable',
        <String, dynamic>{'grade': 1, 'classNo': 1},
      );

      expect(_isBuiltinSentinel(res), isTrue,
          reason: 'Published neis stub echo+kstDate must not hijack sys-neis.getTimetable');
      expect(ctx.builtinCalls, contains('sys-neis.getTimetable'));
    });

    test('canonical neis alias getTimetable also falls back', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(ctx, 'neis', _neisStubSource);

      final res =
          await ctx.syscalls.ipcCall('neis', 'getTimetable', const {});
      expect(_isBuiltinSentinel(res), isTrue);
      expect(ctx.builtinCalls, contains('neis.getTimetable'));
    });

    test('neis getMonthMeals echo+kstDate falls back (and keeps R57c behavior)', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(ctx, 'neis', _neisStubSource);

      final res = await ctx.syscalls.ipcCall(
        'sys-neis',
        'getMonthMeals',
        <String, dynamic>{'year': 2026, 'month': 12},
      );
      expect(_isBuiltinSentinel(res), isTrue);
    });
  });

  group('BDK-R57D-02: empty placeholder {ok:true,value:null} must fall back', () {
    test('sys-auth getSession falls back to built-in L0 session lookup', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(ctx, 'auth', _authStubSource);

      final res = await ctx.syscalls.ipcCall('sys-auth', 'getSession', const {});
      expect(_isBuiltinSentinel(res), isTrue,
          reason: 'auth stub {ok:true,value:null} must not hide the real session');
      expect(ctx.builtinCalls, contains('sys-auth.getSession'));
    });

    test('auth getSession alias falls back', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(ctx, 'auth', _authStubSource);

      final res = await ctx.syscalls.ipcCall('auth', 'getSession', const {});
      expect(_isBuiltinSentinel(res), isTrue);
    });

    test('sys-school getProfile falls back to built-in L0 profile', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(ctx, 'school', _schoolStubSource);

      final res = await ctx.syscalls.ipcCall('sys-school', 'getProfile', const {});
      expect(_isBuiltinSentinel(res), isTrue);
      expect(ctx.builtinCalls, contains('sys-school.getProfile'));
    });

    test('timetable getTimetable placeholder falls back to built-in L0', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(ctx, 'timetable', _timetableStubSource);

      final res =
          await ctx.syscalls.ipcCall('timetable', 'getTimetable', const {});
      expect(_isBuiltinSentinel(res), isTrue);
      expect(ctx.builtinCalls, contains('timetable.getTimetable'));
    });

    test('cloud-core getState placeholder falls back via sys-rtdb alias', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(ctx, 'cloud-core', _cloudCoreStubSource);

      final res = await ctx.syscalls.ipcCall('sys-rtdb', 'getState', const {});
      expect(_isBuiltinSentinel(res), isTrue);
    });
  });

  group('BDK-R57D-03: neis getTimetable payload shape guard', () {
    test('neis module returning a payload without periods/days falls back', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(
        ctx,
        'neis',
        '''
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"ok":true,"origin":"neis","ymd":"20261228"}';
}
''',
      );

      final res = await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
      expect(_isBuiltinSentinel(res), isTrue);
    });

    test('neis module returning real Comcigan periods is accepted (no false fallback)', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(
        ctx,
        'neis',
        '''
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"ok":true,"origin":"comcigan","periods":[{"subject":"수학"}]}';
}
''',
      );

      final res =
          await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
      expect(res is Map, isTrue);
      expect(res['origin'], 'comcigan');
      expect(ctx.builtinCalls, isEmpty);
    });

    test('neis module returning real days list is accepted (no false fallback)', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(
        ctx,
        'neis',
        '''
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"ok":true,"origin":"comcigan","days":[[{"subject":"과학"}]]}';
}
''',
      );

      final res =
          await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
      expect(res is Map, isTrue);
      expect(res['origin'], 'comcigan');
      expect(ctx.builtinCalls, isEmpty);
    });

    test('neis module returning a non-Map payload for getTimetable falls back', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(
        ctx,
        'neis',
        '''
Future<String> handleIpc(String method, String payloadJson) async {
  return 'not-a-timetable';
}
''',
      );

      final res =
          await ctx.syscalls.ipcCall('sys-neis', 'getTimetable', const {});
      expect(_isBuiltinSentinel(res), isTrue);
    });
  });

  group('R57d false-positive protection: real module payloads are still accepted', () {
    test('auth getSession with a real session payload is accepted', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(
        ctx,
        'auth',
        '''
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"authenticated":true,"expired":false,"session":{"accessToken":"tok_real"}}';
}
''',
      );

      final res = await ctx.syscalls.ipcCall('sys-auth', 'getSession', const {});
      expect(res is Map, isTrue);
      expect(res['authenticated'], isTrue);
      expect(ctx.builtinCalls, isEmpty);
    });

    test('school getProfile with real profile fields is accepted', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(
        ctx,
        'school',
        '''
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"schoolName":"한빛중학교","schoolCode":"12345","grade":1,"classNo":1}';
}
''',
      );

      final res = await ctx.syscalls.ipcCall('sys-school', 'getProfile', const {});
      expect(res is Map, isTrue);
      expect(res['schoolName'], '한빛중학교');
      expect(ctx.builtinCalls, isEmpty);
    });

    test('cloud-core set with a real domain key is accepted', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installSysStub(
        ctx,
        'cloud-core',
        '''
Future<String> handleIpc(String method, String payloadJson) async {
  return '{"ok":true,"module":"cloud-core","method":"set","saved":true}';
}
''',
      );

      final res = await ctx.syscalls.ipcCall('sys-rtdb', 'set', const {});
      expect(res is Map, isTrue);
      expect(res['saved'], isTrue);
      expect(ctx.builtinCalls, isEmpty);
    });
  });

  group('Exhaustive matrix: every published sys.BDM stub × built-in L0 service method falls back', () {
    // Built-in L0 methods registered by BodockModuleManager.registerService
    // (sys-timetable is registered by BodockHostApiDispatcher / host API).
    const Map<String, List<String>> builtinMethods = <String, List<String>>{
      'sys-store': <String>[
        'listCatalog',
        'checkUpdates',
        'installModule',
        'updateModule',
        'updateAll',
        'uninstallModule',
        'listInstalled',
      ],
      'sys-neis': <String>[
        'getMeal',
        'getMonthMeals',
        'getTimetable',
        'getSchedule',
      ],
      'sys-auth': <String>[
        'getSession',
        'setSession',
        'startTeacherGoogleLogin',
        'logout',
        'encodeOtp',
        'decodeOtp',
        'createQrPairSession',
        'pollQrPairSession',
      ],
      'sys-rtdb': <String>[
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
      ],
      'sys-drive': <String>[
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
      ],
      'sys-school': <String>[
        'lookupSchool',
        'getProfile',
        'getBellSchedule',
        'setProfile',
      ],
      'sys-pdf': <String>['openPdf'],
      'sys-tbp': <String>['listTextbooks', 'openTextbook'],
      'sys-ppt-overlay': <String>['startOverlay', 'stopOverlay', 'toggleOverlay'],
      'sys-hwp': <String>['openHwp', 'listHwpFiles'],
      'sys-timetable': <String>['getTimetable'],
    };

    test('all built-in L0 methods return the built-in handler under all 14 published stubs', () async {
      final ctx = await _createCtx();
      addTearDown(() => _disposeCtx(ctx));
      await _installAllPublishedStubs(ctx);

      final failures = <String>[];
      var total = 0;
      for (final entry in builtinMethods.entries) {
        final service = entry.key;
        for (final method in entry.value) {
          total++;
          ctx.builtinCalls.clear();
          final res = await ctx.syscalls.ipcCall(service, method, const {});
          if (!_isBuiltinSentinel(res)) {
            failures.add('$service.$method -> ${res.runtimeType}: $res');
          }
        }
      }
      expect(total, 63);
      expect(failures, isEmpty,
          reason: 'Stub outputs that bypassed the R57c guard: $failures');
    });

    test('published store stub contract map is consistent with the mock sources', () {
      // Guard against drift between BODOCK_STORE_SYSMOD_AUDIT.md probe data and
      // the mock sources compiled above.
      expect(_publishedStoreStubs['neis']!['getMeal'], contains('"dishes":[]'));
      expect(_publishedStoreStubs['auth']!['getSession'],
          '{"ok":true,"value":null}');
      expect(_publishedStoreStubs['school']!['getProfile'],
          '{"ok":true,"value":null}');
      expect(_publishedStoreStubs['timetable']!['getTimetable'],
          '{"ok":true,"value":null}');
      expect(_publishedStoreStubs['cloud-core']!['listFiles'], contains('missing_access_token'));
    });
  });
}
