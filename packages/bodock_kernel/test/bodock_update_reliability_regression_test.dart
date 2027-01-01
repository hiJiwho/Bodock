import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _shaA =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const String _shaB =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

http.Response _jsonResp(Map<String, dynamic> body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockKernelUpdateService.androidInstallerOverride = null;
  });

  tearDown(() {
    BodockKernelUpdateService.androidInstallerOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.launcher3.flutter/bridge'),
      null,
    );
  });

  group('1. Store & Sysmod registry mirror freshness', () {
    test(
      'picks fresher fallback store mirror even when primary returns HTTP 200',
      () async {
        final requested = <String>[];
        final client = MockClient((req) async {
          final url = req.url.toString();
          requested.add(url);
          if (url == BodockModuleManager.defaultStoreRegistryUrl) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2026-12-19T17:42:15.055Z',
              'modules': [
                {
                  'id': 'clock',
                  'name': '시계',
                  'version': '2.0.0',
                  'layer': 'firstmod',
                  'entry': 'logic.js',
                  'sha256': _shaA,
                },
              ],
            });
          }
          if (url == BodockModuleManager.storeRepoRegistryUrl) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2026-12-31T10:02:07.638Z',
              'modules': [
                {
                  'id': 'clock',
                  'name': '시계',
                  'version': '2.1.0',
                  'layer': 'firstmod',
                  'entry': 'logic.js',
                  'sha256': _shaB,
                },
                {
                  'id': 'pomodoro-timer',
                  'name': '포모도로 타이머',
                  'version': '2.0.0',
                  'layer': 'firstmod',
                  'entry': 'logic.js',
                  'sha256': _shaB,
                },
              ],
            });
          }
          return http.Response('not found', 404);
        });

        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(client);
        addTearDown(manager.dispose);

        final reg = await manager.fetchRegistry(force: true);
        expect(requested, contains(BodockModuleManager.defaultStoreRegistryUrl));
        expect(requested, contains(BodockModuleManager.storeRepoRegistryUrl));
        expect(reg.modules.length, 2);
        expect(
          reg.modules.firstWhere((m) => m.id == 'clock').version,
          '2.1.0',
        );
      },
    );

    test(
      'picks fresher fallback sysmod mirror when primary sysmod returns stale 200',
      () async {
        final client = MockClient((req) async {
          final url = req.url.toString();
          if (url == BodockDomains.sysmodRegistryUrl) {
            return _jsonResp({
              'schemaVersion': 2,
              'modules': [
                {
                  'id': 'sys-auth',
                  'name': '인증',
                  'version': '2.0.0',
                  'layer': 'sysmod',
                  'entry': 'service.js',
                  'updatedAt': '2026-12-06T09:38:00.000Z',
                  'sha256': _shaA,
                },
              ],
            });
          }
          if (url == BodockModuleManager.fallbackSysmodRegistryUrl) {
            return _jsonResp({
              'schemaVersion': 2,
              'modules': [
                {
                  'id': 'sys-auth',
                  'name': '인증',
                  'version': '2.0.1',
                  'layer': 'sysmod',
                  'entry': 'service.js',
                  'updatedAt': '2026-12-30T09:38:00.000Z',
                  'sha256': _shaB,
                },
              ],
            });
          }
          return http.Response('not found', 404);
        });

        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(client);
        addTearDown(manager.dispose);

        final sysReg = await manager.fetchSysmodRegistry(force: true);
        expect(sysReg.modules.single.version, '2.0.1');
        expect(sysReg.modules.single.sha256, _shaB);
      },
    );
  });

  group('2. Same-version SHA-256 update detection & trust policy', () {
    BodockModuleManifest makeMod({
      required String id,
      required String version,
      required BodockLayer layer,
      String? sha256,
    }) =>
        BodockModuleManifest(
          id: id,
          name: id,
          version: version,
          layer: layer,
          description: 'desc',
          entry: 'logic.js',
          sha256: sha256,
        );

    test('detects same-version SHA-256 change for trusted sysmod and firstmod', () {
      final localSys = makeMod(
        id: 'auth',
        version: '2.0.0',
        layer: BodockLayer.sysmod,
        sha256: _shaA,
      );
      final remoteSys = makeMod(
        id: 'auth',
        version: '2.0.0',
        layer: BodockLayer.sysmod,
        sha256: _shaB,
      );
      expect(BodockModuleManager.hasAvailableModuleUpdate(remoteSys, localSys), isTrue);

      final localFirst = makeMod(
        id: 'clock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        sha256: _shaA,
      );
      final remoteFirst = makeMod(
        id: 'clock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        sha256: _shaB.toUpperCase(),
      );
      expect(
        BodockModuleManager.hasAvailableModuleUpdate(remoteFirst, localFirst),
        isTrue,
      );
    });

    test('rejects same-version SHA-256 change for thirdmod, missing SHA, or downgrade', () {
      final localThird = makeMod(
        id: 'ext-app',
        version: '2.0.0',
        layer: BodockLayer.thirdmod,
        sha256: _shaA,
      );
      final remoteThird = makeMod(
        id: 'ext-app',
        version: '2.0.0',
        layer: BodockLayer.thirdmod,
        sha256: _shaB,
      );
      expect(
        BodockModuleManager.hasAvailableModuleUpdate(remoteThird, localThird),
        isFalse,
      );

      final localNoSha = makeMod(
        id: 'auth',
        version: '2.0.0',
        layer: BodockLayer.sysmod,
        sha256: null,
      );
      final remoteWithSha = makeMod(
        id: 'auth',
        version: '2.0.0',
        layer: BodockLayer.sysmod,
        sha256: _shaB,
      );
      expect(
        BodockModuleManager.hasAvailableModuleUpdate(remoteWithSha, localNoSha),
        isFalse,
      );

      final localNewer = makeMod(
        id: 'auth',
        version: '2.1.0',
        layer: BodockLayer.sysmod,
        sha256: _shaA,
      );
      final remoteOlder = makeMod(
        id: 'auth',
        version: '2.0.0',
        layer: BodockLayer.sysmod,
        sha256: _shaB,
      );
      expect(
        BodockModuleManager.hasAvailableModuleUpdate(remoteOlder, localNewer),
        isFalse,
      );
    });
  });

  group('3. Kernel version.json missing SHA-256 & GitHub release fallback', () {
    test(
      'falls back to GitHub release with SHA-256 when version.json omits sha256',
      () async {
        final client = MockClient((req) async {
          final url = req.url.toString();
          if (url == BodockKernelUpdateService.defaultVersionUrl) {
            return _jsonResp({
              'latestVersion': '0.9.9',
              'buildNumber': 0,
              'releaseNotes': 'v0.9.9 without sha',
              'downloads': {
                'launcher': {
                  'windows':
                      'https://github.com/hiJiwho/Bodock-releases/releases/latest/download/bodock-launcher-windows.zip',
                  'macos':
                      'https://github.com/hiJiwho/Bodock-releases/releases/latest/download/bodock-launcher-macos.zip',
                  'android':
                      'https://github.com/hiJiwho/Bodock-releases/releases/latest/download/bodock-launcher-android.apk',
                },
              },
            });
          }
          if (url == BodockKernelUpdateService.githubLatestReleaseUrl) {
            return _jsonResp({
              'tag_name': 'v0.9.9',
              'name': 'Bodock v0.9.9 Beta',
              'published_at': '2027-01-01T00:00:00Z',
              'body': 'Verified v0.9.9 release',
              'assets': [
                {
                  'name': 'bodock-launcher-windows.zip',
                  'digest': 'sha256:$_shaB',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/v0.9.9/bodock-launcher-windows.zip',
                },
                {
                  'name': 'bodock-launcher-macos.zip',
                  'digest': 'sha256:$_shaB',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/v0.9.9/bodock-launcher-macos.zip',
                },
                {
                  'name': 'bodock-launcher-android.apk',
                  'digest': 'sha256:$_shaB',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/v0.9.9/bodock-launcher-android.apk',
                },
              ],
            });
          }
          return http.Response('unexpected', 500);
        });

        final info = await BodockKernelUpdateService.checkForUpdate(
          edition: 'launcher',
          client: client,
          currentVersionOverride: '0.9.7',
        );

        expect(info, isNotNull);
        expect(info!.source, 'github');
        expect(info.latestVersion, '0.9.9');
        expect(info.sha256, _shaB);
      },
    );

    test(
      'returns version.json directly without GitHub call when valid sha256 is present',
      () async {
        var githubCalled = false;
        final client = MockClient((req) async {
          final url = req.url.toString();
          if (url == BodockKernelUpdateService.defaultVersionUrl) {
            return _jsonResp({
              'latestVersion': '0.9.9',
              'buildNumber': 0,
              'releaseNotes': 'v0.9.9 with sha',
              'downloads': {
                'launcher': {
                  'windows':
                      'https://github.com/hiJiwho/Bodock-releases/releases/latest/download/bodock-launcher-windows.zip',
                  'macos':
                      'https://github.com/hiJiwho/Bodock-releases/releases/latest/download/bodock-launcher-macos.zip',
                  'android':
                      'https://github.com/hiJiwho/Bodock-releases/releases/latest/download/bodock-launcher-android.apk',
                },
              },
              'sha256': {
                'launcher': {
                  'windows': _shaA,
                  'macos': _shaA,
                  'android': _shaA,
                },
              },
            });
          }
          githubCalled = true;
          return http.Response('unexpected', 500);
        });

        final info = await BodockKernelUpdateService.checkForUpdate(
          edition: 'launcher',
          client: client,
          currentVersionOverride: '0.9.7',
        );

        expect(githubCalled, isFalse);
        expect(info, isNotNull);
        expect(info!.source, 'bdo');
        expect(info.sha256, _shaA);
      },
    );
  });

  group('4. Web A/B slot store durable persistence failure rollback', () {
    test(
      'fails closed and rolls back active slot when web durable write returns false',
      () async {
        final store = BodockAbSlotStore.web();
        await store.init();

        final v1Bytes = Uint8List.fromList(utf8.encode('module-v1-payload'));
        final v2Bytes = Uint8List.fromList(utf8.encode('module-v2-payload'));

        final firstOk = await store.silentAbUpdate(
          moduleId: 'sys-test',
          tier: 'system',
          version: '2.0.0',
          encryptedBytes: v1Bytes,
          expectedSha256: BodockModuleCrypto.sha256Hex(v1Bytes),
          skipIfInUse: false,
        );
        expect(firstOk, isTrue);
        expect(store.getRecord('sys-test')?.activeSlot, 'a');

        // Simulate IndexedDB + localStorage both failing on slot B write.
        store.webSavePackageOverride = (key, payload) async {
          if (key.endsWith('_b')) return false;
          return true;
        };

        await expectLater(
          store.silentAbUpdate(
            moduleId: 'sys-test',
            tier: 'system',
            version: '2.0.0',
            encryptedBytes: v2Bytes,
            expectedSha256: BodockModuleCrypto.sha256Hex(v2Bytes),
            skipIfInUse: false,
          ),
          throwsA(isA<StateError>()),
        );

        // Previous active slot A must remain intact and enabled.
        final rec = store.getRecord('sys-test');
        expect(rec, isNotNull);
        expect(rec!.activeSlot, 'a');
        expect(rec.enabled, isTrue);
        expect(rec.activeSha256, BodockModuleCrypto.sha256Hex(v1Bytes));
      },
    );
  });

  group('5. Android verified local APK installer & fail-closed return', () {
    test(
      'invokes native installApk with local verified APK filePath and returns false on failure',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('bodock_apk_test_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        final apkFile = File('${tempDir.path}/bodock-launcher-android.apk');
        await apkFile.writeAsBytes([0x50, 0x4b, 0x03, 0x04]);

        const info = BodockKernelUpdateInfo(
          latestVersion: '0.9.9',
          buildNumber: 0,
          releaseNotes: 'android test',
          downloadUrl:
              'https://github.com/hiJiwho/Bodock-releases/releases/download/v0.9.9/bodock-launcher-android.apk',
          sha256: _shaA,
        );

        String? receivedMethod;
        Map<Object?, Object?>? receivedArgs;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.launcher3.flutter/bridge'),
          (call) async {
            receivedMethod = call.method;
            receivedArgs = call.arguments as Map<Object?, Object?>?;
            return true;
          },
        );

        final launchedOk =
            await BodockKernelUpdateService.launchPlatformInstallerForTest(
          apkFile,
          info,
          forceAndroid: true,
        );
        expect(launchedOk, isTrue);
        expect(receivedMethod, 'installApk');
        expect(receivedArgs?['filePath'], apkFile.path);

        // Failure case: channel returns false -> must return false (never true).
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.launcher3.flutter/bridge'),
          (call) async => false,
        );
        final launchedFalse =
            await BodockKernelUpdateService.launchPlatformInstallerForTest(
          apkFile,
          info,
          forceAndroid: true,
        );
        expect(launchedFalse, isFalse);

        // Exception case: channel throws -> must fail closed (return false).
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.launcher3.flutter/bridge'),
          (call) async => throw PlatformException(code: 'NO_INSTALLER'),
        );
        final launchedErr =
            await BodockKernelUpdateService.launchPlatformInstallerForTest(
          apkFile,
          info,
          forceAndroid: true,
        );
        expect(launchedErr, isFalse);
      },
    );
  });

  group('6. Static source & metadata invariants', () {
    test('hosting/bdo/kernel/version.json includes valid 64-hex launcher sha256 map', () {
      final root = Directory.current.path.endsWith('bodock_kernel')
          ? Directory.current.parent.parent.path
          : Directory.current.path;
      final versionFile = File('$root/hosting/bdo/kernel/version.json');
      final decoded = jsonDecode(versionFile.readAsStringSync()) as Map<String, dynamic>;
      final shaRoot = decoded['sha256'] as Map<String, dynamic>?;
      final launcherSha = shaRoot?['launcher'] as Map<String, dynamic>?;
      expect(launcherSha, isNotNull);
      for (final osKey in ['windows', 'macos', 'android']) {
        expect(
          BodockKernelUpdateService.isValidSha256(launcherSha![osKey]?.toString()),
          isTrue,
          reason: 'version.json missing valid sha256 for launcher.$osKey',
        );
      }
    });
  });
}
