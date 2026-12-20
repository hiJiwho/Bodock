import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter/material.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _compileModuleBdm({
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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('4-Tier Spec, Canonical IDs, and Schema v3 Manifest', () {
    test('canonicalizes legacy IDs and resolves aliases bidirectionally', () {
      expect(BodockModuleIds.canonicalize('sys-auth'), 'auth');
      expect(BodockModuleIds.canonicalize('mod-clock'), 'clock');
      expect(BodockModuleIds.canonicalize('second-layer'), 'webview');
      expect(BodockModuleIds.canonicalize('clock'), 'clock');

      expect(
        BodockModuleIds.aliasesFor('clock'),
        containsAll(['clock', 'mod-clock']),
      );
      expect(
        BodockModuleIds.aliasesFor('mod-clock'),
        containsAll(['mod-clock', 'clock']),
      );
      expect(BodockModuleIds.isSystemModule('auth'), isTrue);
      expect(BodockModuleIds.isSystemModule('sys-auth'), isTrue);
      expect(BodockModuleIds.isSystemModule('clock'), isFalse);
    });

    test('parses schema v3 fields and enforces system hasWidget == false', () {
      final sysManifest = BodockModuleManifest.fromJson({
        'id': 'auth',
        'name': 'Auth',
        'version': '2.0.0',
        'tier': 'system',
        'format': 'sys.BDM',
        'url': 'https://cdn.bodock.dev/auth.sys.BDM',
        'modes': ['classroom', 'teacher'],
        'sizeBytes': 4096,
        'sha256': 'abc123',
        'entryLibrary': 'package:auth/main.dart',
        'hasUi': true,
        'hasBoot': true,
        'hasWidget': true, // Must be overridden to false for system tier!
        'widget': {'enabled': true, 'defaultSpanX': 2, 'defaultSpanY': 2},
        'permissions': ['os.loopbackServer'],
      });

      expect(sysManifest.resolvedTier, BodockTier.system);
      expect(sysManifest.isBdmPackage, isTrue);
      expect(sysManifest.sizeBytes, 4096);
      expect(sysManifest.hasBoot, isTrue);
      expect(sysManifest.entryLibrary, 'package:auth/main.dart');
      // CRITICAL: system tier widgets are FORBIDDEN!
      expect(sysManifest.hasWidget, isFalse);

      final firstManifest = BodockModuleManifest.fromJson({
        'id': 'dday',
        'name': 'D-Day',
        'version': '1.0.0',
        'tier': 'first',
        'format': 'flutter.BDM',
        'url': 'https://cdn.bodock.dev/dday.flutter.BDM',
        'widget': {
          'enabled': true,
          'entry': 'buildWidget',
          'defaultSpanX': 2,
          'defaultSpanY': 1,
          'minSpanX': 1,
          'minSpanY': 1,
          'maxSpanX': 4,
          'maxSpanY': 2,
          'refreshSec': 60,
        },
      });
      expect(firstManifest.resolvedTier, BodockTier.first);
      expect(firstManifest.hasWidget, isTrue);
      expect(firstManifest.widget?.defaultSpanX, 2);
      expect(firstManifest.widget?.defaultSpanY, 1);
      expect(firstManifest.widget?.refreshSec, 60);

      final thirdManifest = BodockModuleManifest.fromJson({
        'id': 'quiz-web',
        'name': 'Quiz Web',
        'version': '1.0.0',
        'tier': 'third',
        'format': 'web.BDM',
        'url': 'https://cdn.bodock.dev/quiz-web.web.BDM',
        'widget': {'enabled': true, 'entry': 'widget.html'},
      });
      expect(thirdManifest.resolvedTier, BodockTier.third);
      expect(thirdManifest.hasWidget, isTrue);
      expect(thirdManifest.widget?.entry, 'widget.html');
    });
  });

  group('BodockRootBridge 4-Tier Permission Guard & System APIs', () {
    test('enforces strict 4-tier permissions across system/first/second/third', () async {
      final bridge = BodockRootBridge(
        onLaunchProcess: (exe, args, cwd, detached) async => {
          'ok': true,
          'exe': exe,
          'pid': 1234,
        },
      );
      await bridge.init();

      bridge.registerIpc('auth.getToken', (_) => '{"token":"secret"}');
      bridge.registerIpc('cloud-core.list', (_) => '{"files":[]}');
      bridge.registerIpc('class-messaging.send', (_) => '{"sent":true}');
      bridge.registerIpc('school.getProfile', (_) => '{"school":"BoDock High"}');
      bridge.registerIpc('neis.getMeal', (_) => '{"meal":"Bibimbap"}');
      bridge.registerIpc('timetable.getToday', (_) => '{"periods":[]}');

      // 1. system: ALL APIs allowed
      final sysProc = await bridge.osLaunchProcess(
        'POWERPNT.EXE',
        callerTier: BodockTier.system,
        callerModuleId: 'office-overlay',
      );
      expect(sysProc['ok'], isTrue);
      expect(
        await bridge.callIpc('auth.getToken', '{}', BodockTier.system, 'store'),
        contains('secret'),
      );

      // 2. first: official APIs allowed, os.launchProcess BLOCKED
      expect(
        await bridge.callIpc('auth.getToken', '{}', BodockTier.first, 'cloud'),
        contains('secret'),
      );
      expect(
        await bridge.callIpc('cloud-core.list', '{}', BodockTier.first, 'cloud'),
        contains('files'),
      );
      expect(
        () => bridge.osLaunchProcess(
          'POWERPNT.EXE',
          callerTier: BodockTier.first,
          callerModuleId: 'clock',
        ),
        throwsA(isA<BodockPermissionException>()),
      );

      // 3. second & third: public APIs allowed, privileged APIs HARD BLOCKED
      for (final extTier in [BodockTier.second, BodockTier.third]) {
        expect(
          await bridge.callIpc('school.getProfile', '{}', extTier, 'ext-app'),
          contains('BoDock High'),
        );
        expect(
          await bridge.callIpc('neis.getMeal', '{}', extTier, 'ext-app'),
          contains('Bibimbap'),
        );
        expect(
          await bridge.callIpc('timetable.getToday', '{}', extTier, 'ext-app'),
          contains('periods'),
        );

        // HARD BLOCK auth, cloud-core, class-messaging, os.launchProcess, arbitrary fs
        expect(
          () => bridge.callIpc('auth.getToken', '{}', extTier, 'ext-app'),
          throwsA(isA<BodockPermissionException>()),
        );
        expect(
          () => bridge.callIpc('cloud-core.list', '{}', extTier, 'ext-app'),
          throwsA(isA<BodockPermissionException>()),
        );
        expect(
          () => bridge.callIpc('class-messaging.send', '{}', extTier, 'ext-app'),
          throwsA(isA<BodockPermissionException>()),
        );
        expect(
          () => bridge.osLaunchProcess(
            'cmd.exe',
            callerTier: extTier,
            callerModuleId: 'ext-app',
          ),
          throwsA(isA<BodockPermissionException>()),
        );
        expect(
          () => bridge.fsReadText(
            '/etc/passwd',
            callerTier: extTier,
            callerModuleId: 'ext-app',
          ),
          throwsA(isA<BodockPermissionException>()),
        );
      }

      // 4. KV isolation for external tiers
      await bridge.kvSet('token', 'sys_secret', callerTier: BodockTier.system);
      await bridge.kvSet(
        'token',
        'ext_a_val',
        callerTier: BodockTier.third,
        callerModuleId: 'ext-a',
      );
      expect(
        await bridge.kvGet(
          'token',
          callerTier: BodockTier.third,
          callerModuleId: 'ext-a',
        ),
        'ext_a_val',
      );
      expect(
        await bridge.kvGet(
          'token',
          callerTier: BodockTier.third,
          callerModuleId: 'ext-b',
        ),
        isNull,
      );
      expect(
        await bridge.kvGet('token', callerTier: BodockTier.system),
        'sys_secret',
      );

      // 5. openModuleApp: external can open own app, blocked from opening other apps
      String? openedMod;
      bridge.onOpenModuleApp = (id, params) {
        openedMod = id;
      };
      await bridge.openModuleApp(
        'ext-a',
        callerTier: BodockTier.third,
        callerModuleId: 'ext-a',
      );
      expect(openedMod, 'ext-a');
      expect(
        () => bridge.openModuleApp(
          'auth',
          callerTier: BodockTier.third,
          callerModuleId: 'ext-a',
        ),
        throwsA(isA<BodockPermissionException>()),
      );
    });

    test('supports fs, zip, crypto (sha256/hmac/totp), and windowOverlay', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_bridge_fs_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final bridge = BodockRootBridge();
      final filePath = '${tmp.path}/hello.txt';
      expect(await bridge.fsWriteText(filePath, 'Bo-dock v2'), isTrue);
      expect(await bridge.fsExists(filePath), isTrue);
      expect(await bridge.fsReadText(filePath), 'Bo-dock v2');
      final listed = await bridge.fsList(tmp.path);
      expect(listed.any((e) => e['name'] == 'hello.txt'), isTrue);

      // ZIP round-trip
      final zipBytes = bridge.zipCreate({
        'a.txt': Uint8List.fromList(utf8.encode('alpha')),
        'sub/b.txt': Uint8List.fromList(utf8.encode('beta')),
      });
      final extracted = await bridge.zipExtract(zipBytes);
      expect(utf8.decode(extracted['a.txt']!), 'alpha');
      expect(utf8.decode(extracted['sub/b.txt']!), 'beta');

      // Crypto: HMAC-SHA256 & RFC 6238 TOTP
      final mac = bridge.hmacSha256Text('key', 'msg');
      expect(mac.length, 64);
      // RFC 6238 test secret (JBSWY3DPEHPK3PXP)
      const secret = 'JBSWY3DPEHPK3PXP';
      const ts = 1700000000;
      final code = bridge.totpGenerate(secret, timestampSeconds: ts);
      expect(code.length, 6);
      expect(bridge.totpVerify(secret, code, timestampSeconds: ts), isTrue);
      expect(bridge.totpVerify(secret, '000000', timestampSeconds: ts), isFalse);

      // Window overlay
      final overlay = await bridge.osWindowOverlay(
        enabled: true,
        opacity: 0.85,
        alwaysOnTop: true,
        passThrough: false,
      );
      expect(overlay['enabled'], isTrue);
      expect(bridge.windowOverlayState['opacity'], 0.85);
    });
  });

  group('BodockNativeWebView', () {
    testWidgets('loads URL/HTML, evaluates JS, and relays raw JS->Dart messages', (tester) async {
      final controller = BodockNativeWebViewController();
      String? receivedJsMsg;
      controller.headlessJsEvaluator = (script) async => 'eval:$script';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockNativeWebView(
              controller: controller,
              initialHtml: '<h1>Hello BoDock</h1>',
              onJsMessage: (msg) => receivedJsMsg = msg,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.isReady, isTrue);
      expect(controller.currentHtml, '<h1>Hello BoDock</h1>');

      final res = await controller.evaluateJavascript('window.test = 1');
      expect(res, 'eval:window.test = 1');

      controller.dispatchJsMessage('{"type":"ping"}');
      expect(receivedJsMsg, '{"type":"ping"}');

      await controller.loadUrl('https://bodock.web.app');
      await tester.pump();
      expect(controller.currentUrl, 'https://bodock.web.app');

      controller.dispose();
    });
  });

  group('BodockEvalPlugin, .BDM Install, Widget Hot-Swap & Syscall IPC', () {
    test('compiled .BDM module calls BodockRootBridge via BodockEvalPlugin with tier guard', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_eval_plugin_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final abStore = BodockAbSlotStore(tmp);
      await abStore.init();
      final bridge = BodockRootBridge();
      await bridge.init();
      bridge.registerIpc('auth.getToken', (_) => '{"token":"top-secret"}');
      bridge.registerIpc('school.getProfile', (_) => '{"school":"Hanbit"}');

      final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

      // Second-party module calling allowed school IPC & blocked auth IPC
      final extBdm = _compileModuleBdm(
        moduleId: 'ext-reader',
        source: '''
import 'package:bodock_root/bridge.dart';

String getIdentity() => '\${bodockModuleId()}:\${bodockModuleTier()}';

Future<String> callSchool() async {
  return await bodockCall('ipc.call', '{"channel":"school.getProfile","payload":{}}');
}

Future<String> callAuthBlocked() async {
  return await bodockCall('ipc.call', '{"channel":"auth.getToken","payload":{}}');
}
''',
      );

      await abStore.silentAbUpdate(
        moduleId: 'ext-reader',
        tier: 'second',
        version: '1.0.0',
        encryptedBytes: extBdm,
      );

      final idRes = await runtime.executeFunction(
        moduleId: 'ext-reader',
        libraryUri: 'package:ext_reader/main.dart',
        functionName: 'getIdentity',
      );
      expect(idRes.ok, isTrue);
      expect(idRes.value, 'ext-reader:second');

      final schoolRes = await runtime.executeFunction(
        moduleId: 'ext-reader',
        libraryUri: 'package:ext_reader/main.dart',
        functionName: 'callSchool',
      );
      expect(schoolRes.ok, isTrue);
      final schoolVal = await (schoolRes.value as Future);
      expect(schoolVal.toString(), contains('Hanbit'));

      final authRes = await runtime.executeFunction(
        moduleId: 'ext-reader',
        libraryUri: 'package:ext_reader/main.dart',
        functionName: 'callAuthBlocked',
      );
      expect(authRes.ok, isTrue);
      final authVal = await (authRes.value as Future);
      expect(authVal.toString(), contains('BodockPermissionException'));
    });

    test('BodockSyscalls.ipcCall prioritizes installed .sys.BDM and falls back on failure', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_sys_ipc_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final abStore = BodockAbSlotStore(tmp);
      await abStore.init();
      final bridge = BodockRootBridge();
      final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);
      final syscalls = BodockSyscalls(evcRuntime: runtime);

      syscalls.registerService('neis', (method, params) {
        return {'source': 'builtin', 'method': method};
      });

      // Before installing neis.sys.BDM -> uses built-in
      final r0 = await syscalls.ipcCall('neis', 'getMeal');
      expect(r0['source'], 'builtin');

      // Install neis.sys.BDM v1
      final neisV1 = _compileModuleBdm(
        moduleId: 'neis',
        source: '''
String handleIpc(String method, String payloadJson) {
  return '{"source":"sys-bdm-v1","origin":"neis","dishes":["Bibimbap"],"method":"' + method + '"}';
}
''',
      );
      await abStore.silentAbUpdate(
        moduleId: 'neis',
        tier: 'system',
        version: '1.0.0',
        encryptedBytes: neisV1,
      );

      final r1 = await syscalls.ipcCall('neis', 'getMeal');
      expect(r1['source'], 'sys-bdm-v1');
      // Legacy alias sys-neis also routes to installed neis.sys.BDM!
      final rAlias = await syscalls.ipcCall('sys-neis', 'getMeal');
      expect(rAlias['source'], 'sys-bdm-v1');
    });

    testWidgets(
      'BodockModuleManager.installModule routes .BDM to A/B store and BodockRfwView hot-swaps home widget (buildWidget) while rejecting system widgets',
      (tester) async {
        final tmp = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('bodock_widget_hotswap_'),
        ))!;
        addTearDown(() async {
          await tester.runAsync(() async {
            if (await tmp.exists()) await tmp.delete(recursive: true);
          });
        });

        final abStore = BodockAbSlotStore(tmp);
        await tester.runAsync(() => abStore.init());
        final bridge = BodockRootBridge();
        final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);
        final manager = BodockModuleManager()..attachEvcRuntime(runtime);
        addTearDown(manager.dispose);

        // Write a real .flutter.BDM file locally and install via manager.installModule()!
        final ddayBdm = _compileModuleBdm(
          moduleId: 'dday',
          source: '''
import 'package:flutter/widgets.dart';

Widget buildRoot() {
  return Center(child: Text('DDAY_FULL_APP', textDirection: TextDirection.ltr));
}

Widget buildWidget(int spanX, int spanY) {
  return Center(child: Text('DDAY_WIDGET_' + spanX.toString() + 'x' + spanY.toString(), textDirection: TextDirection.ltr));
}
''',
        );
        final bdmFile = File('${tmp.path}/dday.flutter.BDM');
        await tester.runAsync(() => bdmFile.writeAsBytes(ddayBdm));

        final manifest = BodockModuleManifest.fromJson({
          'id': 'dday',
          'name': 'D-Day',
          'version': '1.0.0',
          'tier': 'first',
          'format': 'flutter.BDM',
          'url': bdmFile.uri.toString(),
          'sha256': BodockModuleCrypto.sha256Hex(ddayBdm),
          'widget': {'enabled': true, 'defaultSpanX': 2, 'defaultSpanY': 1},
        });

        await tester.runAsync(() => manager.installModule(manifest));
        expect(abStore.getRecord('dday')?.activeVersion, '1.0.0');

        // Render in widget mode -> should invoke buildWidget(2, 1)!
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockRfwView(
                manager: manager,
                module: manifest,
                isWidgetMode: true,
                spanX: 2,
                spanY: 1,
                evcRuntime: runtime,
              ),
            ),
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
        expect(find.text('DDAY_WIDGET_2x1'), findsOneWidget);

        // Verify system tier widget is REJECTED in widget mode!
        final sysManifest = BodockModuleManifest.fromJson({
          'id': 'auth',
          'name': 'Auth',
          'version': '1.0.0',
          'tier': 'system',
          'format': 'sys.BDM',
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockRfwView(
                manager: manager,
                module: sysManifest,
                isWidgetMode: true,
                evcRuntime: runtime,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(SizedBox), findsWidgets);
      },
    );
  });
}
