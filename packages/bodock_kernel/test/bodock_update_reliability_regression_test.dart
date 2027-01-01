import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/runtime/bodock_web_package_store_engine.dart';
import 'package:crypto/crypto.dart' as crypto;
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

  group('7. Multi-mirror 38-module merge & Bodock-only OOBE preservation', () {
    // Canonical 38 module IDs from PR #382 fixture (31 common + 6 official store + 1 Bodock-only oobe).
    const canonical38Ids = <String>[
      'auth',
      'class-messaging',
      'cloud-core',
      'files-core',
      'neis',
      'office-overlay',
      'pdf-viewer',
      'pen-tools',
      'scheduler',
      'school',
      'store',
      'tbp-viewer',
      'timetable',
      'webview',
      'oobe',
      'assessment',
      'calendar',
      'class-msg',
      'clock',
      'cloud',
      'meal',
      'meal-call',
      'memo',
      'otp-passkey',
      'pendock',
      'teacher-hub',
      'drive-manager',
      'files',
      'calculator',
      'noise',
      'random',
      'search',
      'video',
      'pdf-pen',
      'timer-web',
      'team-scoreboard',
      'class-routine-timer',
      'pomodoro-timer',
    ];

    Map<String, dynamic> makeEntry(
      String id, {
      String version = '2.0.0',
      String? sha256 = _shaA,
      String? url,
      bool pending = false,
      String layer = 'firstmod',
    }) {
      return <String, dynamic>{
        'id': id,
        'name': id,
        'version': version,
        'layer': layer,
        'format': 'web.BDM',
        'entry': 'index.html',
        if (pending) 'pending': true,
        if (sha256 != null) 'sha256': sha256,
        'downloadUrl': url ?? 'https://cdn.example.com/mods/$id.web.BDM',
      };
    }

    test(
      'fetchRegistry merges newer 37-module external mirror with stale 38-module Bodock mirror without dropping oobe or weakening integrity',
      () async {
        final bodock38Modules = <Map<String, dynamic>>[
          for (final id in canonical38Ids)
            if (id == 'oobe')
              <String, dynamic>{
                'id': 'oobe',
                'name': 'OOBE',
                'version': '1.0.0',
                'tier': 'system',
                'layer': 'sysmod',
                'format': 'sys.BDM',
                'encrypted': true,
                'pending': true,
                'required': false,
                'url': '',
              }
            else
              makeEntry(id, version: '2.0.0', sha256: _shaA),
        ];

        // External 37-module Bodock-store (no oobe) with newer generatedAt and mixed conflicts:
        // - clock: newer version 2.1.0 + valid shaB -> MUST win
        // - meal: same version 2.0.0 + valid shaB (newer timestamp) -> MUST win
        // - memo: downgrade 1.0.0 -> MUST NOT downgrade (Bodock 2.0.0 preserved)
        // - calendar: missing sha256 -> MUST NOT weaken integrity (Bodock shaA preserved)
        // - files: untrusted http:// URL -> MUST NOT weaken URL trust (Bodock https:// preserved)
        // - noise: pending=true -> MUST NOT replace active module with pending
        final external37Modules = <Map<String, dynamic>>[
          for (final id in canonical38Ids.where((id) => id != 'oobe'))
            if (id == 'clock')
              makeEntry('clock', version: '2.1.0', sha256: _shaB)
            else if (id == 'meal')
              makeEntry('meal', version: '2.0.0', sha256: _shaB)
            else if (id == 'memo')
              makeEntry('memo', version: '1.0.0', sha256: _shaB)
            else if (id == 'calendar')
              makeEntry('calendar', version: '2.1.0', sha256: null)
            else if (id == 'files')
              makeEntry(
                'files',
                version: '2.1.0',
                sha256: _shaB,
                url: 'http://insecure.example.com/files.web.BDM',
              )
            else if (id == 'noise')
              makeEntry('noise', version: '2.1.0', sha256: _shaB, pending: true)
            else
              makeEntry(id, version: '2.0.0', sha256: _shaA),
        ];

        final client = MockClient((req) async {
          final url = req.url.toString();
          if (url == BodockModuleManager.defaultStoreRegistryUrl) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2026-12-19T17:42:15.055Z',
              'modules': bodock38Modules,
            });
          }
          if (url == BodockModuleManager.storeRepoRegistryUrl) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T12:00:00.000Z',
              'modules': external37Modules,
            });
          }
          return http.Response('not found', 404);
        });

        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(client);
        addTearDown(manager.dispose);

        final merged = await manager.fetchRegistry(force: true);
        expect(merged.modules.length, 38);
        expect(
          merged.modules.map((m) => m.id).toSet(),
          equals(canonical38Ids.toSet()),
        );

        final oobe = merged.modules.firstWhere((m) => m.id == 'oobe');
        expect(oobe.isPending, isTrue);
        expect(oobe.layer, BodockLayer.sysmod);

        final clock = merged.modules.firstWhere((m) => m.id == 'clock');
        expect(clock.version, '2.1.0');
        expect(clock.sha256, _shaB);

        final meal = merged.modules.firstWhere((m) => m.id == 'meal');
        expect(meal.version, '2.0.0');
        expect(meal.sha256, _shaB);

        final memo = merged.modules.firstWhere((m) => m.id == 'memo');
        expect(memo.version, '2.0.0');
        expect(memo.sha256, _shaA);

        final calendar = merged.modules.firstWhere((m) => m.id == 'calendar');
        expect(calendar.sha256, _shaA);

        final files = merged.modules.firstWhere((m) => m.id == 'files');
        expect(files.packageUrl, startsWith('https://'));

        final noise = merged.modules.firstWhere((m) => m.id == 'noise');
        expect(noise.isPending, isFalse);
      },
    );

    test(
      'fetchRegistry handles partial mirror outage via secondary fallback and preserves all 38 modules',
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
                for (final id in canonical38Ids)
                  if (id == 'oobe')
                    <String, dynamic>{
                      'id': 'oobe',
                      'name': 'OOBE',
                      'version': '1.0.0',
                      'tier': 'system',
                      'layer': 'sysmod',
                      'format': 'sys.BDM',
                      'encrypted': true,
                      'pending': true,
                      'required': false,
                      'url': '',
                    }
                  else
                    makeEntry(id, version: '2.0.0', sha256: _shaA),
              ],
            });
          }
          if (url == BodockModuleManager.storeRepoRegistryUrl) {
            return http.Response('upstream error', 503);
          }
          if (url == BodockModuleManager.fallbackStoreRegistryUrl) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T12:00:00.000Z',
              'modules': [
                makeEntry('clock', version: '2.2.0', sha256: _shaB),
              ],
            });
          }
          return http.Response('unavailable', 502);
        });

        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(client);
        addTearDown(manager.dispose);

        final merged = await manager.fetchRegistry(force: true);
        expect(requested, contains(BodockModuleManager.fallbackStoreRegistryUrl));
        expect(merged.modules.length, 38);
        expect(merged.modules.any((m) => m.id == 'oobe'), isTrue);
        expect(
          merged.modules.firstWhere((m) => m.id == 'clock').version,
          '2.2.0',
        );
      },
    );
  });

  group('8. silentSyncAndForceUpdateAll real path: no downgrades, trusted SHA, malformed rejection', () {
    Uint8List buildPlainWebBdmZip(String html) {
      final archive = Archive()
        ..addFile(ArchiveFile('index.html', html.length, utf8.encode(html)))
        ..addFile(
          ArchiveFile(
            'manifest.json',
            2,
            utf8.encode('{}'),
          ),
        );
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test(
      'excludes downgrades & malformed entries while applying upgrades and same-version trusted SHA updates',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('bodock_sync_test_');
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final upgradeBytes = buildPlainWebBdmZip('<h1>upgrade v2</h1>');
        final upgradeSha = crypto.sha256.convert(upgradeBytes).toString();
        final sameVerBytes = buildPlainWebBdmZip('<h1>samever shaB</h1>');
        final sameVerSha = crypto.sha256.convert(sameVerBytes).toString();

        final initialInstalled = <Map<String, dynamic>>[
          BodockModuleManifest(
            id: 'sys-downgrade',
            name: 'Sys Downgrade',
            version: '2.0.0',
            layer: BodockLayer.sysmod,
            format: 'web.BDM',
            entry: 'index.html',
            downloadUrl: 'https://cdn.example.com/sys-downgrade.web.BDM',
            sha256: _shaA,
          ).toJson(),
          BodockModuleManifest(
            id: 'sys-upgrade',
            name: 'Sys Upgrade',
            version: '1.0.0',
            layer: BodockLayer.sysmod,
            format: 'web.BDM',
            entry: 'index.html',
            downloadUrl: 'https://cdn.example.com/sys-upgrade.web.BDM',
            sha256: _shaA,
          ).toJson(),
          BodockModuleManifest(
            id: 'sys-samever-sha',
            name: 'Sys SameVer SHA',
            version: '1.5.0',
            layer: BodockLayer.sysmod,
            format: 'web.BDM',
            entry: 'index.html',
            downloadUrl: 'https://cdn.example.com/sys-samever-sha.web.BDM',
            sha256: _shaA,
          ).toJson(),
          BodockModuleManifest(
            id: 'sys-malformed',
            name: 'Sys Malformed',
            version: '1.0.0',
            layer: BodockLayer.sysmod,
            format: 'web.BDM',
            entry: 'index.html',
            downloadUrl: 'https://cdn.example.com/sys-malformed.web.BDM',
            sha256: _shaA,
          ).toJson(),
        ];

        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_installed_modules_v1': jsonEncode(initialInstalled),
          'bodock_uninstalled_modules_v1': <String>[
            'clock',
            'timetable',
            'meal',
            'cloud',
            'assessment',
            'pendock',
            'random',
            'noise',
            'class-msg',
            'teacher-hub',
            'meal-call',
            'mod-clock',
            'mod-timetable',
            'mod-meal',
            'mod-cloud',
            'mod-assessment',
            'mod-pendock',
            'mod-randomdock',
            'mod-noisedock',
            'mod-msgdock-teacher',
            'mod-teacher',
            'mod-mealcall-teacher',
            'mod-assessment-teacher',
          ],
        });

        final downloadedUrls = <String>[];
        final client = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T12:00:00.000Z',
              'modules': [
                {
                  'id': 'sys-downgrade',
                  'name': 'Sys Downgrade',
                  'version': '1.0.0',
                  'layer': 'sysmod',
                  'format': 'web.BDM',
                  'entry': 'index.html',
                  'downloadUrl': 'https://cdn.example.com/sys-downgrade.web.BDM',
                  'sha256': upgradeSha,
                },
                {
                  'id': 'sys-upgrade',
                  'name': 'Sys Upgrade',
                  'version': '2.0.0',
                  'layer': 'sysmod',
                  'format': 'web.BDM',
                  'entry': 'index.html',
                  'downloadUrl': 'https://cdn.example.com/sys-upgrade.web.BDM',
                  'sha256': upgradeSha,
                },
                {
                  'id': 'sys-samever-sha',
                  'name': 'Sys SameVer SHA',
                  'version': '1.5.0',
                  'layer': 'sysmod',
                  'format': 'web.BDM',
                  'entry': 'index.html',
                  'downloadUrl': 'https://cdn.example.com/sys-samever-sha.web.BDM',
                  'sha256': sameVerSha,
                },
                {
                  'id': 'sys-malformed',
                  'name': 'Sys Malformed',
                  'version': 'not-a-semver',
                  'layer': 'sysmod',
                  'format': 'web.BDM',
                  'entry': 'index.html',
                  'downloadUrl': 'https://cdn.example.com/sys-malformed.web.BDM',
                  'sha256': 'bad-sha',
                },
              ],
            });
          }
          downloadedUrls.add(url);
          if (url == 'https://cdn.example.com/sys-upgrade.web.BDM') {
            return http.Response.bytes(upgradeBytes, 200);
          }
          if (url == 'https://cdn.example.com/sys-samever-sha.web.BDM') {
            return http.Response.bytes(sameVerBytes, 200);
          }
          return http.Response('unexpected download', 500);
        });

        final abStore = BodockAbSlotStore(Directory('${tempDir.path}/ab'));
        final bridge = BodockRootBridge();
        await abStore.init();
        await bridge.init();
        final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(client)
          ..attachEvcRuntime(runtime);
        addTearDown(manager.dispose);
        await manager.loadLocalState();

        final updatedCount = await manager.silentSyncAndForceUpdateAll(
          timeout: const Duration(seconds: 10),
        );

        expect(updatedCount, 2);
        expect(
          downloadedUrls,
          unorderedEquals(<String>[
            'https://cdn.example.com/sys-upgrade.web.BDM',
            'https://cdn.example.com/sys-samever-sha.web.BDM',
          ]),
        );
        expect(
          manager.installedModules
              .firstWhere((m) => m.id == 'sys-downgrade')
              .version,
          '2.0.0',
        );
        expect(
          manager.installedModules
              .firstWhere((m) => m.id == 'sys-upgrade')
              .version,
          '2.0.0',
        );
        expect(
          manager.installedModules
              .firstWhere((m) => m.id == 'sys-samever-sha')
              .sha256,
          sameVerSha,
        );
        expect(
          manager.installedModules
              .firstWhere((m) => m.id == 'sys-malformed')
              .version,
          '1.0.0',
        );
      },
    );
  });

  group('9. In-use skip accuracy & transactional rollback on failure injection', () {
    Uint8List buildPlainWebBdmZip(String html) {
      final archive = Archive()
        ..addFile(ArchiveFile('index.html', html.length, utf8.encode(html)))
        ..addFile(ArchiveFile('manifest.json', 2, utf8.encode('{}')));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test(
      'in-use module skip does not increment updatedCount and preserves availableUpdates',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('bodock_inuse_');
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final v1Bytes = buildPlainWebBdmZip('<h1>v1</h1>');
        final v1Sha = crypto.sha256.convert(v1Bytes).toString();
        final v2Bytes = buildPlainWebBdmZip('<h1>v2</h1>');
        final v2Sha = crypto.sha256.convert(v2Bytes).toString();

        final client = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T12:00:00.000Z',
              'modules': [
                {
                  'id': 'clock',
                  'name': '시계',
                  'version': '2.0.0',
                  'layer': 'firstmod',
                  'format': 'web.BDM',
                  'entry': 'index.html',
                  'downloadUrl': 'https://cdn.example.com/clock-v2.web.BDM',
                  'sha256': v2Sha,
                },
              ],
            });
          }
          if (url == 'https://cdn.example.com/clock-v1.web.BDM') {
            return http.Response.bytes(v1Bytes, 200);
          }
          if (url == 'https://cdn.example.com/clock-v2.web.BDM') {
            return http.Response.bytes(v2Bytes, 200);
          }
          return http.Response('not found', 404);
        });

        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_uninstalled_modules_v1': <String>[
            'clock',
            'timetable',
            'meal',
            'cloud',
            'assessment',
            'pendock',
            'random',
            'noise',
            'class-msg',
            'teacher-hub',
            'meal-call',
            'mod-clock',
            'mod-timetable',
            'mod-meal',
            'mod-cloud',
            'mod-assessment',
            'mod-pendock',
            'mod-randomdock',
            'mod-noisedock',
            'mod-msgdock-teacher',
            'mod-teacher',
            'mod-mealcall-teacher',
            'mod-assessment-teacher',
          ],
        });

        final abStore = BodockAbSlotStore(Directory('${tempDir.path}/ab'));
        final bridge = BodockRootBridge();
        await abStore.init();
        await bridge.init();
        final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(client)
          ..attachEvcRuntime(runtime);
        addTearDown(manager.dispose);
        await manager.loadLocalState();

        // Install v1 first.
        final v1 = BodockModuleManifest(
          id: 'clock',
          name: '시계',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          format: 'web.BDM',
          entry: 'index.html',
          downloadUrl: 'https://cdn.example.com/clock-v1.web.BDM',
          sha256: v1Sha,
        );
        final r1 = await manager.installModuleWithResult(v1);
        expect(r1.wasInstalled, isTrue);

        // Detect available v2 update, then mark module in-use.
        final updates = await manager.checkAllUpdates();
        expect(updates.any((m) => m.id == 'clock' && m.version == '2.0.0'), isTrue);
        abStore.markInUse('clock');

        final updatedCount = await manager.silentSyncAndForceUpdateAll(
          timeout: const Duration(seconds: 10),
        );
        expect(updatedCount, 0);
        expect(
          manager.installedModules.firstWhere((m) => m.id == 'clock').version,
          '1.0.0',
        );
        expect(
          manager.availableUpdates.any((m) => m.id == 'clock' && m.version == '2.0.0'),
          isTrue,
        );
      },
    );

    test(
      'failure injection (HTTP 500, SHA-256 mismatch, prefs setString==false) fails closed and rolls back in-memory + A/B slot',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('bodock_rollback_');
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final v1Bytes = buildPlainWebBdmZip('<h1>v1</h1>');
        final v1Sha = crypto.sha256.convert(v1Bytes).toString();
        final v2Bytes = buildPlainWebBdmZip('<h1>v2</h1>');
        final v2Sha = crypto.sha256.convert(v2Bytes).toString();

        var httpMode = 'ok';
        final client = MockClient((req) async {
          final url = req.url.toString();
          if (url == 'https://cdn.example.com/clock-v1.web.BDM') {
            return http.Response.bytes(v1Bytes, 200);
          }
          if (url == 'https://cdn.example.com/clock-v2.web.BDM') {
            if (httpMode == '500') return http.Response('server error', 500);
            if (httpMode == 'badsha') return http.Response.bytes(v1Bytes, 200);
            return http.Response.bytes(v2Bytes, 200);
          }
          return http.Response('not found', 404);
        });

        final abStore = BodockAbSlotStore(Directory('${tempDir.path}/ab'));
        final bridge = BodockRootBridge();
        await abStore.init();
        await bridge.init();
        final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(client)
          ..attachEvcRuntime(runtime);
        addTearDown(manager.dispose);
        await manager.loadLocalState();

        final v1 = BodockModuleManifest(
          id: 'clock',
          name: '시계',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          format: 'web.BDM',
          entry: 'index.html',
          downloadUrl: 'https://cdn.example.com/clock-v1.web.BDM',
          sha256: v1Sha,
        );
        await manager.installModule(v1);
        final v1Record = abStore.getRecord('clock')!;
        expect(v1Record.activeVersion, '1.0.0');

        final v2 = v1.copyWith(
          version: '2.0.0',
          downloadUrl: 'https://cdn.example.com/clock-v2.web.BDM',
          sha256: v2Sha,
        );

        // 1. HTTP 500 -> throws HttpException, state unchanged.
        httpMode = '500';
        await expectLater(
          manager.installModule(v2),
          throwsA(isA<HttpException>()),
        );
        expect(abStore.getRecord('clock')!.activeVersion, '1.0.0');
        expect(
          manager.installedModules.firstWhere((m) => m.id == 'clock').version,
          '1.0.0',
        );

        // 2. SHA-256 mismatch -> throws StateError, state unchanged.
        httpMode = 'badsha';
        await expectLater(
          manager.installModule(v2),
          throwsA(isA<StateError>()),
        );
        expect(abStore.getRecord('clock')!.activeVersion, '1.0.0');

        // 3. Persistence failure (prefs.setString == false) -> throws StateError AND rolls back both _installed and A/B slot.
        httpMode = 'ok';
        manager.persistInstalledOverride = (_, __) async => false;
        await expectLater(
          manager.installModule(v2),
          throwsA(isA<StateError>()),
        );
        expect(
          manager.installedModules.firstWhere((m) => m.id == 'clock').version,
          '1.0.0',
        );
        expect(abStore.getRecord('clock')!.activeVersion, '1.0.0');
        expect(manager.hasPendingInstalledPersist, isTrue);
      },
    );
  });

  group('10. Android downloadAndInstall real path: launch != install completed', () {
    test(
      'downloadAndInstall on Android does not persist lastPublishedAt so cancelling installer never blocks retries',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('bodock_apk_dl_');
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final apkBytes = utf8.encode('PK\x03\x04fake-verified-apk-payload');
        final apkSha = crypto.sha256.convert(apkBytes).toString();
        const publishedAt = '2027-01-01T10:00:00Z';

        String? launchedPath;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.launcher3.flutter/bridge'),
          (call) async {
            if (call.method == 'installApk') {
              launchedPath =
                  (call.arguments as Map<Object?, Object?>?)?['filePath']
                      as String?;
              return true; // Installer Activity opened; user later taps Cancel.
            }
            return null;
          },
        );

        final downloadClient = MockClient((req) async {
          if (req.url.toString().endsWith('.apk')) {
            return http.Response.bytes(apkBytes, 200);
          }
          return http.Response('not found', 404);
        });

        final info = BodockKernelUpdateInfo(
          latestVersion: '0.9.9',
          buildNumber: 99,
          releaseNotes: 'Android APK update',
          downloadUrl:
              'https://github.com/hiJiwho/Bodock-releases/releases/download/latest/bodock-launcher-android.apk',
          assetName: 'bodock-launcher-android.apk',
          sha256: apkSha,
          publishedAt: publishedAt,
        );

        final launched = await BodockKernelUpdateService.downloadAndInstall(
          info,
          client: downloadClient,
          tempDirOverride: tempDir,
          forceAndroid: true,
        );
        expect(launched, isTrue);
        expect(launchedPath, isNotNull);
        expect(File(launchedPath!).existsSync(), isTrue);

        // Critical invariant: Android installer launch MUST NOT write lastPublishedAt.
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('bodock_kernel_last_published_at'), isNull);

        // Simulate retry after user cancelled installer dialog: rolling `latest`
        // release with same published_at must STILL be offered by checkForUpdate().
        final retryCheckClient = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('version.json')) {
            return http.Response('not found', 404);
          }
          if (url.contains('api.github.com/repos/')) {
            return _jsonResp({
              'tag_name': 'latest',
              'name': 'Bodock Rolling Release',
              'published_at': publishedAt,
              'body': 'sha256: $apkSha',
              'assets': [
                {
                  'name': 'bodock-launcher-windows.zip',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/latest/bodock-launcher-windows.zip',
                },
                {
                  'name': 'bodock-launcher-android.apk',
                  'browser_download_url':
                      'https://github.com/hiJiwho/Bodock-releases/releases/download/latest/bodock-launcher-android.apk',
                },
              ],
            });
          }
          return http.Response('not found', 404);
        });

        final retryInfo = await BodockKernelUpdateService.checkForUpdate(
          edition: 'launcher',
          client: retryCheckClient,
        );
        expect(retryInfo, isNotNull);
        expect(retryInfo!.publishedAt, publishedAt);
      },
    );
  });

  group('11. Mandatory SHA-256 on higher-version updates & non-BDM ZIP installs', () {
    Uint8List buildZip(Map<String, List<int>> files) {
      final archive = Archive();
      for (final e in files.entries) {
        archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
      }
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test(
      'fetchRegistry -> silentSyncAndForceUpdateAll & installModule reject missing/blank/malformed SHA while preserving installed data and pending oobe',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bodock_sha_mandatory_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final v1Zip = buildZip({
          'manifest.json': utf8.encode(jsonEncode({'id': 'legacy-zip', 'version': '1.0.0'})),
          'service.js': utf8.encode('V1_TRUSTED_BYTES'),
        });
        final v1Sha = BodockModuleCrypto.sha256Hex(v1Zip);

        final v2Zip = buildZip({
          'manifest.json': utf8.encode(jsonEncode({'id': 'legacy-zip', 'version': '2.0.0'})),
          'service.js': utf8.encode('V2_UNVERIFIED_BYTES'),
        });

        final bdmV1 = BodockModuleCrypto.encrypt(
          plaintext: Uint8List.fromList([1, 2, 3, 4]),
          moduleId: 'clock',
        );
        final bdmV1Sha = BodockModuleCrypto.sha256Hex(bdmV1);
        final mealV1 = BodockModuleCrypto.encrypt(
          plaintext: Uint8List.fromList([9, 10, 11, 12]),
          moduleId: 'meal',
        );
        final mealV1Sha = BodockModuleCrypto.sha256Hex(mealV1);
        final bdmV2 = BodockModuleCrypto.encrypt(
          plaintext: Uint8List.fromList([5, 6, 7, 8]),
          moduleId: 'clock',
        );

        final abStore = BodockAbSlotStore(tempDir);
        await abStore.init();
        final runtime = BodockEvcRuntime(abStore: abStore, bridge: BodockRootBridge());

        final v2Requests = <String>[];
        final httpClient = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('-v2.')) {
            v2Requests.add(url);
          }
          if (url.contains('registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T08:00:00Z',
              'modules': [
                // Higher version non-BDM ZIP with MISSING sha256
                {
                  'id': 'legacy-zip',
                  'name': 'Legacy Zip',
                  'version': '2.0.0',
                  'layer': 'secondmod',
                  'entry': 'service.js',
                  'downloadUrl': 'https://bdo.753210.xyz/modules/legacy-zip-v2.bodock',
                },
                // Higher version BDM with BLANK sha256
                {
                  'id': 'clock',
                  'name': '시계',
                  'version': '2.0.0',
                  'layer': 'firstmod',
                  'format': 'flutter.BDM',
                  'url': 'https://bdo.753210.xyz/first/clock-v2.flutter.BDM',
                  'sha256': '   ',
                  'entry': 'main.evc',
                },
                // Higher version BDM with MALFORMED sha256
                {
                  'id': 'meal',
                  'name': '급식',
                  'version': '2.0.0',
                  'layer': 'firstmod',
                  'format': 'flutter.BDM',
                  'url': 'https://bdo.753210.xyz/first/meal-v2.flutter.BDM',
                  'sha256': 'not-a-valid-64-hex-sha',
                  'entry': 'main.evc',
                },
                // Un-installable pending oobe metadata (must remain in catalog)
                {
                  'id': 'oobe',
                  'name': 'OOBE',
                  'version': '2.0.0',
                  'layer': 'sysmod',
                  'format': 'sys.BDM',
                  'url': 'https://bdo.753210.xyz/sysmod/oobe.sys.BDM',
                  'sha256': '',
                  'pending': true,
                  'entry': 'main.evc',
                },
              ],
            });
          }
          if (url.endsWith('legacy-zip-v1.bodock')) {
            return http.Response.bytes(v1Zip, 200);
          }
          if (url.endsWith('legacy-zip-v2.bodock')) {
            return http.Response.bytes(v2Zip, 200);
          }
          if (url.endsWith('clock-v1.flutter.BDM')) {
            return http.Response.bytes(bdmV1, 200);
          }
          if (url.endsWith('meal-v1.flutter.BDM')) {
            return http.Response.bytes(mealV1, 200);
          }
          if (url.endsWith('clock-v2.flutter.BDM') || url.endsWith('meal-v2.flutter.BDM')) {
            return http.Response.bytes(bdmV2, 200);
          }
          return http.Response('not found', 404);
        });

        final manager = BodockModuleManager()
          ..attachEvcRuntime(runtime)
          ..configureModuleHttpClientForTest(httpClient);
        addTearDown(manager.dispose);

        // Pre-install trusted v1 ZIP and v1 BDM
        final installedZip = await manager.installModule(BodockModuleManifest(
          id: 'legacy-zip',
          name: 'Legacy Zip',
          version: '1.0.0',
          layer: BodockLayer.secondmod,
          entry: 'service.js',
          downloadUrl: 'https://bdo.753210.xyz/modules/legacy-zip-v1.bodock',
          sha256: v1Sha,
        ));
        final installedClock = await manager.installModule(BodockModuleManifest(
          id: 'clock',
          name: '시계',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          format: 'flutter.BDM',
          url: 'https://bdo.753210.xyz/first/clock-v1.flutter.BDM',
          sha256: bdmV1Sha,
          entry: 'main.evc',
        ));
        final installedMeal = await manager.installModule(BodockModuleManifest(
          id: 'meal',
          name: '급식',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          format: 'flutter.BDM',
          url: 'https://bdo.753210.xyz/first/meal-v1.flutter.BDM',
          sha256: mealV1Sha,
          entry: 'main.evc',
        ));

        // 1. fetchRegistry preserves pending oobe metadata
        final reg = await manager.fetchRegistry(force: true);
        expect(reg.modules.any((m) => m.id == 'oobe' && m.isPending), isTrue);

        // 2. hasAvailableModuleUpdate rejects higher version when SHA is missing/blank/malformed
        final remoteZipMissing = reg.modules.firstWhere((m) => m.id == 'legacy-zip');
        final remoteClockBlank = reg.modules.firstWhere((m) => m.id == 'clock');
        final remoteMealMalformed = reg.modules.firstWhere((m) => m.id == 'meal');
        expect(BodockModuleManager.hasAvailableModuleUpdate(remoteZipMissing, installedZip), isFalse);
        expect(BodockModuleManager.hasAvailableModuleUpdate(remoteClockBlank, installedClock), isFalse);
        expect(BodockModuleManager.hasAvailableModuleUpdate(remoteMealMalformed, installedMeal), isFalse);

        // 3. silentSyncAndForceUpdateAll does not download or install any unverified module
        await manager.silentSyncAndForceUpdateAll(
          timeout: const Duration(seconds: 5),
        );
        expect(v2Requests, isEmpty);
        expect(manager.getInstalled('legacy-zip')?.version, '1.0.0');
        expect(manager.getInstalled('clock')?.version, '1.0.0');
        expect(manager.getInstalled('meal')?.version, '1.0.0');

        // 4. Direct installModule fails closed on missing, blank, and malformed SHA-256
        for (final badSha in <String?>[null, '', '   ', 'deadbeef']) {
          await expectLater(
            manager.installModule(BodockModuleManifest(
              id: 'legacy-zip',
              name: 'Legacy Zip',
              version: '2.0.0',
              layer: BodockLayer.secondmod,
              entry: 'service.js',
              downloadUrl: 'https://bdo.753210.xyz/modules/legacy-zip-v2.bodock',
              sha256: badSha,
            )),
            throwsA(isA<StateError>()),
          );
          await expectLater(
            manager.installModule(BodockModuleManifest(
              id: 'clock',
              name: '시계',
              version: '2.0.0',
              layer: BodockLayer.firstmod,
              format: 'flutter.BDM',
              url: 'https://bdo.753210.xyz/first/clock-v2.flutter.BDM',
              sha256: badSha,
              entry: 'main.evc',
            )),
            throwsA(isA<StateError>()),
          );
        }

        // Verify original installed ZIP bytes & metadata untouched
        expect(manager.getInstalled('legacy-zip')?.version, '1.0.0');
        expect(
          File('${installedZip.localPath}/service.js').readAsStringSync(),
          'V1_TRUSTED_BYTES',
        );
        expect(manager.getInstalled('clock')?.version, '1.0.0');
        expect(abStore.getRecord('clock')?.activeVersion, '1.0.0');
      },
    );
  });

  group('12. Non-BDM ZIP transactional backup & disk+metadata rollback', () {
    Uint8List buildZip(Map<String, List<int>> files) {
      final archive = Archive();
      for (final e in files.entries) {
        archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
      }
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test(
      'retains backup until prefs commit completes and restores exact disk bytes, metadata, active state & availableUpdates on setString==false, exception, and file failure',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bodock_zip_tx_rollback_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final v1Bytes = buildZip({
          'manifest.json': utf8.encode(jsonEncode({'id': 'tx-zip', 'version': '1.0.0'})),
          'service.js': utf8.encode('V1_ORIGINAL_DISK_BYTES'),
        });
        final v1Sha = BodockModuleCrypto.sha256Hex(v1Bytes);

        final v2Bytes = buildZip({
          'manifest.json': utf8.encode(jsonEncode({'id': 'tx-zip', 'version': '2.0.0'})),
          'service.js': utf8.encode('V2_NEW_DISK_BYTES'),
        });
        final v2Sha = BodockModuleCrypto.sha256Hex(v2Bytes);

        final badSlipZip = buildZip({
          '../escape.txt': utf8.encode('EVIL_TRAVERSAL'),
        });
        final badSlipSha = BodockModuleCrypto.sha256Hex(badSlipZip);

        final httpClient = MockClient((req) async {
          final url = req.url.toString();
          if (url.endsWith('tx-zip-v1.bodock')) return http.Response.bytes(v1Bytes, 200);
          if (url.endsWith('tx-zip-v2.bodock')) return http.Response.bytes(v2Bytes, 200);
          if (url.endsWith('tx-zip-bad.bodock')) return http.Response.bytes(badSlipZip, 200);
          if (url.contains('registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T09:00:00Z',
              'modules': [
                {
                  'id': 'tx-zip',
                  'name': 'TX Zip',
                  'version': '2.0.0',
                  'layer': 'secondmod',
                  'entry': 'service.js',
                  'downloadUrl': 'https://bdo.753210.xyz/modules/tx-zip-v2.bodock',
                  'sha256': v2Sha,
                },
              ],
            });
          }
          return http.Response('not found', 404);
        });

        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(httpClient);
        addTearDown(manager.dispose);

        final v1 = BodockModuleManifest(
          id: 'tx-zip',
          name: 'TX Zip',
          version: '1.0.0',
          layer: BodockLayer.secondmod,
          entry: 'service.js',
          downloadUrl: 'https://bdo.753210.xyz/modules/tx-zip-v1.bodock',
          sha256: v1Sha,
        );
        final installedV1 = await manager.installModule(v1);
        final modDirPath = installedV1.localPath!;
        expect(File('$modDirPath/service.js').readAsStringSync(), 'V1_ORIGINAL_DISK_BYTES');

        // Populate availableUpdates via real checkForUpdates()
        await manager.checkAllUpdates();
        expect(manager.getAvailableUpdate('tx-zip')?.version, '2.0.0');

        final v2 = BodockModuleManifest(
          id: 'tx-zip',
          name: 'TX Zip',
          version: '2.0.0',
          layer: BodockLayer.secondmod,
          entry: 'service.js',
          downloadUrl: 'https://bdo.753210.xyz/modules/tx-zip-v2.bodock',
          sha256: v2Sha,
        );

        // Failure injection A: prefs.setString returns false
        manager.persistInstalledOverride = (_, __) async => false;
        await expectLater(manager.installModule(v2), throwsA(isA<StateError>()));
        expect(File('$modDirPath/service.js').readAsStringSync(), 'V1_ORIGINAL_DISK_BYTES');
        expect(manager.getInstalled('tx-zip')?.version, '1.0.0');
        expect(manager.getAvailableUpdate('tx-zip')?.version, '2.0.0');
        expect(manager.isModuleRunnable('tx-zip'), isTrue);

        // Failure injection B: prefs commit throws an exception
        manager.persistInstalledOverride = (_, __) async => throw Exception('simulated prefs write error');
        await expectLater(manager.installModule(v2), throwsA(isA<Exception>()));
        expect(File('$modDirPath/service.js').readAsStringSync(), 'V1_ORIGINAL_DISK_BYTES');
        expect(manager.getInstalled('tx-zip')?.version, '1.0.0');
        expect(manager.getAvailableUpdate('tx-zip')?.version, '2.0.0');
        expect(manager.isModuleRunnable('tx-zip'), isTrue);

        // Failure injection C: file/staging failure (zip-slip)
        manager.persistInstalledOverride = null;
        await expectLater(
          manager.installModule(BodockModuleManifest(
            id: 'tx-zip',
            name: 'TX Zip',
            version: '2.0.0',
            layer: BodockLayer.secondmod,
            entry: 'service.js',
            downloadUrl: 'https://bdo.753210.xyz/modules/tx-zip-bad.bodock',
            sha256: badSlipSha,
          )),
          throwsA(isA<FormatException>()),
        );
        expect(File('$modDirPath/service.js').readAsStringSync(), 'V1_ORIGINAL_DISK_BYTES');
        expect(manager.getInstalled('tx-zip')?.version, '1.0.0');
        expect(manager.getAvailableUpdate('tx-zip')?.version, '2.0.0');

        // Confirm no stale backup/staging directories left behind
        final parentEntries = Directory(modDirPath).parent.listSync();
        expect(
          parentEntries.where((e) => e.path.contains('.backup_') || e.path.contains('.staging_')),
          isEmpty,
        );
      },
    );
  });

  group('13. Registry merge pending->active trust/version/SHA policy via real fetchRegistry', () {
    test(
      'blocks pending(2.0.0 + valid SHA) -> active(1.0.0 / missing SHA) downgrade while allowing safe pending -> active promotion and preserving 38 modules + oobe',
      () async {
        SharedPreferences.setMockInitialValues({});

        const baselineIds = <String>[
          'auth', 'class-messaging', 'cloud-core', 'files-core', 'neis',
          'office-overlay', 'pdf-viewer', 'pen-tools', 'scheduler', 'school',
          'store', 'tbp-viewer', 'timetable', 'webview',
          'assessment', 'calendar', 'class-msg', 'clock', 'cloud', 'meal',
          'meal-call', 'memo', 'otp-passkey', 'pendock', 'teacher-hub',
          'drive-manager', 'files', 'calculator', 'noise', 'random', 'search',
          'video', 'pdf-pen', 'timer-web', 'team-scoreboard',
          'class-routine-timer', 'pomodoro-timer',
        ];

        Map<String, dynamic> mkMod(
          String id, {
          String version = '2.0.0',
          String sha = _shaA,
          bool pending = false,
          String layer = 'firstmod',
          String format = 'flutter.BDM',
        }) =>
            {
              'id': id,
              'name': id,
              'version': version,
              'layer': layer,
              'format': format,
              'url': 'https://bdo.753210.xyz/mod/$id.$format',
              'sha256': sha,
              'pending': pending,
              'entry': 'main.evc',
            };

        // Mirror 0 (Bodock): 37 baseline + oobe(pending), with:
        // - `pdf-pen` pending:true at 2.0.0 with valid SHA (must NOT be downgraded by active 1.0.0/no-SHA!)
        // - `timer-web` pending:true at 1.0.0 with empty SHA (CAN be safely promoted by active 1.0.0 + valid SHA!)
        final bodockMods = <Map<String, dynamic>>[
          for (final id in baselineIds)
            if (id == 'pdf-pen')
              mkMod(id, version: '2.0.0', sha: _shaA, pending: true)
            else if (id == 'timer-web')
              mkMod(id, version: '1.0.0', sha: '', pending: true)
            else
              mkMod(id),
          mkMod('oobe', version: '2.0.0', sha: '', pending: true, layer: 'sysmod', format: 'sys.BDM'),
        ];

        // Mirror 1 (External): newer generatedAt, 37 modules (no oobe), with:
        // - `pdf-pen` active (pending:false) at OLDER 1.0.0 + missing SHA -> MUST BE REJECTED!
        // - `timer-web` active (pending:false) at 1.0.0 + valid SHA + HTTPS -> MUST BE PROMOTED!
        final externalMods = <Map<String, dynamic>>[
          for (final id in baselineIds)
            if (id == 'pdf-pen')
              mkMod(id, version: '1.0.0', sha: '', pending: false)
            else if (id == 'timer-web')
              mkMod(id, version: '1.0.0', sha: _shaB, pending: false)
            else
              mkMod(id),
        ];

        final client = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('Bodock/main/hosting/bodock/store/registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T01:00:00Z',
              'modules': bodockMods,
            });
          }
          if (url.contains('Bodock-store/main/registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T09:00:00Z',
              'modules': externalMods,
            });
          }
          return http.Response('not found', 404);
        });

        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(client);
        addTearDown(manager.dispose);

        final merged = await manager.fetchRegistry(force: true);
        expect(merged.modules.length, 38);
        expect(merged.modules.any((m) => m.id == 'oobe' && m.isPending), isTrue);

        // pdf-pen MUST stay 2.0.0 with valid SHA (pending->active downgrade/integrity loss blocked)
        final pdfPen = merged.modules.firstWhere((m) => m.id == 'pdf-pen');
        expect(pdfPen.version, '2.0.0');
        expect(pdfPen.sha256, _shaA);
        expect(pdfPen.isPending, isTrue);

        // timer-web IS safely promoted to active 1.0.0 with valid SHA
        final timerWeb = merged.modules.firstWhere((m) => m.id == 'timer-web');
        expect(timerWeb.version, '1.0.0');
        expect(timerWeb.sha256, _shaB);
        expect(timerWeb.isPending, isFalse);
      },
    );
  });

  group('14. Canonical alias collision handling via real fetchRegistry', () {
    test(
      'deduplicates clock/mod-clock and auth/sys-auth under canonical ID without duplicating or downgrading while preserving cloud + drive-manager + oobe (38 modules)',
      () async {
        SharedPreferences.setMockInitialValues({});

        const baselineIds = <String>[
          'auth', 'class-messaging', 'cloud-core', 'files-core', 'neis',
          'office-overlay', 'pdf-viewer', 'pen-tools', 'scheduler', 'school',
          'store', 'tbp-viewer', 'timetable', 'webview',
          'assessment', 'calendar', 'class-msg', 'clock', 'cloud', 'meal',
          'meal-call', 'memo', 'otp-passkey', 'pendock', 'teacher-hub',
          'drive-manager', 'files', 'calculator', 'noise', 'random', 'search',
          'video', 'pdf-pen', 'timer-web', 'team-scoreboard',
          'class-routine-timer', 'pomodoro-timer',
        ];

        Map<String, dynamic> mkMod(
          String id, {
          String version = '2.0.0',
          String sha = _shaA,
          bool pending = false,
          String layer = 'firstmod',
          String format = 'flutter.BDM',
        }) =>
            {
              'id': id,
              'name': id,
              'version': version,
              'layer': layer,
              'format': format,
              'url': 'https://bdo.753210.xyz/mod/$id.$format',
              'sha256': sha,
              'pending': pending,
              'entry': 'main.evc',
            };

        // Mirror 0 (Bodock): 38 canonical modules (includes clock 2.0.0, auth 2.0.0, cloud, drive-manager, oobe)
        final bodockMods = <Map<String, dynamic>>[
          for (final id in baselineIds) mkMod(id, version: '2.0.0', sha: _shaA),
          mkMod('oobe', version: '2.0.0', sha: '', pending: true, layer: 'sysmod', format: 'sys.BDM'),
        ];

        // Mirror 1 (External): uses legacy aliases `mod-clock` (newer 2.1.0) and `sys-auth` (older 1.5.0)
        final externalMods = <Map<String, dynamic>>[
          mkMod('mod-clock', version: '2.1.0', sha: _shaB),
          mkMod('sys-auth', version: '1.5.0', sha: _shaB, layer: 'sysmod', format: 'sys.BDM'),
        ];

        final client = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('Bodock/main/hosting/bodock/store/registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T01:00:00Z',
              'modules': bodockMods,
            });
          }
          if (url.contains('Bodock-store/main/registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T09:00:00Z',
              'modules': externalMods,
            });
          }
          return http.Response('not found', 404);
        });

        final manager = BodockModuleManager()
          ..configureModuleHttpClientForTest(client);
        addTearDown(manager.dispose);

        final merged = await manager.fetchRegistry(force: true);

        // Must remain exactly 38 modules (no duplicate clock + mod-clock or auth + sys-auth!)
        expect(merged.modules.length, 38);

        // clock / mod-clock collapsed into 1 entry with newer version 2.1.0
        final clockMatches = merged.modules
            .where((m) => BodockModuleIds.canonicalize(m.id) == 'clock')
            .toList();
        expect(clockMatches.length, 1);
        expect(clockMatches.first.version, '2.1.0');
        expect(clockMatches.first.sha256, _shaB);

        // auth / sys-auth collapsed into 1 entry keeping higher 2.0.0 (no downgrade to 1.5.0)
        final authMatches = merged.modules
            .where((m) => BodockModuleIds.canonicalize(m.id) == 'auth')
            .toList();
        expect(authMatches.length, 1);
        expect(authMatches.first.version, '2.0.0');
        expect(authMatches.first.id, 'auth');

        // Distinct packages cloud, drive-manager, and pending oobe all preserved
        expect(merged.modules.any((m) => m.id == 'cloud'), isTrue);
        expect(merged.modules.any((m) => m.id == 'drive-manager'), isTrue);
        expect(merged.modules.any((m) => m.id == 'oobe' && m.isPending), isTrue);
      },
    );
  });

  group('15. Local third-party archive install transactional rollback (Bytes & LocalFile)', () {
    Uint8List buildZip(Map<String, List<int>> files) {
      final archive = Archive();
      for (final e in files.entries) {
        archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
      }
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    Uint8List buildWebBdmZip(String id, String version, String htmlBody) {
      return buildZip({
        'manifest.json': utf8.encode(jsonEncode({
          'id': id,
          'name': 'Local $id',
          'version': version,
          'layer': 'secondmod',
          'format': 'web.BDM',
          'entry': 'index.html',
        })),
        'index.html': utf8.encode('<html><body>$htmlBody</body></html>'),
      });
    }

    test(
      'installThirdPartyFromBytes rolls back disk bytes, A/B slot, metadata, runnable state & availableUpdates on setString==false, prefs exception, and archive failure',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bodock_local_bytes_tx_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final abStore = BodockAbSlotStore(Directory('${tempDir.path}/ab_slots'));
        final bridge = BodockRootBridge();
        await abStore.init();
        await bridge.init();
        final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

        final v1Bytes = buildWebBdmZip('local-bytes-app', '1.0.0', 'BYTES_V1_TRUSTED');
        final v2Bytes = buildWebBdmZip('local-bytes-app', '2.0.0', 'BYTES_V2_CANDIDATE');
        final v2Sha = BodockModuleCrypto.sha256Hex(v2Bytes);
        final slipBytes = buildZip({
          'manifest.json': utf8.encode(jsonEncode({
            'id': 'local-bytes-app',
            'name': 'Local local-bytes-app',
            'version': '2.0.0',
            'layer': 'secondmod',
            'format': 'web.BDM',
            'entry': 'index.html',
          })),
          '../escape.txt': utf8.encode('ZIP_SLIP_ATTACK'),
        });

        final httpClient = MockClient((req) async {
          if (req.url.toString().contains('registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T09:00:00Z',
              'modules': [
                {
                  'id': 'local-bytes-app',
                  'name': 'Local local-bytes-app',
                  'version': '2.0.0',
                  'layer': 'secondmod',
                  'format': 'web.BDM',
                  'entry': 'index.html',
                  'url': 'https://bdo.753210.xyz/mod/local-bytes-app-v2.web.BDM',
                  'sha256': v2Sha,
                },
              ],
            });
          }
          return http.Response('not found', 404);
        });

        final manager = BodockModuleManager()
          ..attachEvcRuntime(runtime)
          ..configureModuleHttpClientForTest(httpClient);
        addTearDown(manager.dispose);

        // Install v1 cleanly via real public installThirdPartyFromBytes()
        final installedV1 = await manager.installThirdPartyFromBytes(
          v1Bytes,
          fileName: 'local-bytes-app-v1.web.BDM',
        );
        final modDirPath = installedV1.localPath!;
        expect(
          File('$modDirPath/index.html').readAsStringSync(),
          '<html><body>BYTES_V1_TRUSTED</body></html>',
        );
        expect(abStore.getRecord('local-bytes-app')?.activeVersion, '1.0.0');
        expect(manager.getInstalled('local-bytes-app')?.version, '1.0.0');
        expect(manager.isModuleRunnable('local-bytes-app'), isTrue);

        // Populate availableUpdates via real checkAllUpdates()
        await manager.checkAllUpdates();
        expect(manager.getAvailableUpdate('local-bytes-app')?.version, '2.0.0');

        // Failure A: prefs.setString == false
        manager.persistInstalledOverride = (_, __) async => false;
        await expectLater(
          manager.installThirdPartyFromBytes(
            v2Bytes,
            fileName: 'local-bytes-app-v2.web.BDM',
          ),
          throwsA(isA<StateError>()),
        );
        expect(
          File('$modDirPath/index.html').readAsStringSync(),
          '<html><body>BYTES_V1_TRUSTED</body></html>',
        );
        expect(abStore.getRecord('local-bytes-app')?.activeVersion, '1.0.0');
        expect(manager.getInstalled('local-bytes-app')?.version, '1.0.0');
        expect(manager.isModuleRunnable('local-bytes-app'), isTrue);
        expect(manager.getAvailableUpdate('local-bytes-app')?.version, '2.0.0');

        // Failure B: prefs throws exception
        manager.persistInstalledOverride =
            (_, __) async => throw Exception('simulated prefs write failure');
        await expectLater(
          manager.installThirdPartyFromBytes(
            v2Bytes,
            fileName: 'local-bytes-app-v2.web.BDM',
          ),
          throwsA(isA<Exception>()),
        );
        expect(
          File('$modDirPath/index.html').readAsStringSync(),
          '<html><body>BYTES_V1_TRUSTED</body></html>',
        );
        expect(abStore.getRecord('local-bytes-app')?.activeVersion, '1.0.0');
        expect(manager.getInstalled('local-bytes-app')?.version, '1.0.0');
        expect(manager.isModuleRunnable('local-bytes-app'), isTrue);
        expect(manager.getAvailableUpdate('local-bytes-app')?.version, '2.0.0');

        // Failure C: zip-slip archive failure
        manager.persistInstalledOverride = null;
        await expectLater(
          manager.installThirdPartyFromBytes(
            slipBytes,
            fileName: 'local-bytes-app-bad.web.BDM',
          ),
          throwsA(isA<StateError>()),
        );
        expect(
          File('$modDirPath/index.html').readAsStringSync(),
          '<html><body>BYTES_V1_TRUSTED</body></html>',
        );
        expect(abStore.getRecord('local-bytes-app')?.activeVersion, '1.0.0');
        expect(manager.getInstalled('local-bytes-app')?.version, '1.0.0');
        expect(manager.isModuleRunnable('local-bytes-app'), isTrue);
        expect(manager.getAvailableUpdate('local-bytes-app')?.version, '2.0.0');

        // Control: normal retry succeeds cleanly on installThirdPartyFromBytes
        final installedV2 = await manager.installThirdPartyFromBytes(
          v2Bytes,
          fileName: 'local-bytes-app-v2.web.BDM',
        );
        expect(installedV2.version, '2.0.0');
        expect(
          File('$modDirPath/index.html').readAsStringSync(),
          '<html><body>BYTES_V2_CANDIDATE</body></html>',
        );
        expect(abStore.getRecord('local-bytes-app')?.activeVersion, '2.0.0');
        expect(manager.getInstalled('local-bytes-app')?.version, '2.0.0');
        expect(manager.isModuleRunnable('local-bytes-app'), isTrue);
        expect(manager.getAvailableUpdate('local-bytes-app'), isNull);

        // Verify zero leftover staging/backup/rollback_discard directories
        final leftovers = Directory(modDirPath).parent.listSync().where(
          (e) =>
              e.path.contains('.backup_') ||
              e.path.contains('.staging_') ||
              e.path.contains('.rollback_discard_'),
        );
        expect(leftovers, isEmpty);
      },
    );

    test(
      'installThirdPartyFromLocalFile rolls back disk bytes, A/B slot, metadata, runnable state & availableUpdates on setString==false, prefs exception, missing file, and zip-slip, then succeeds cleanly on retry',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bodock_local_file_tx_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final abStore = BodockAbSlotStore(Directory('${tempDir.path}/ab_slots'));
        final bridge = BodockRootBridge();
        await abStore.init();
        await bridge.init();
        final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

        final v1Bytes = buildWebBdmZip('local-file-app', '1.0.0', 'FILE_V1_TRUSTED');
        final v2Bytes = buildWebBdmZip('local-file-app', '2.0.0', 'FILE_V2_PROMOTED');
        final v2Sha = BodockModuleCrypto.sha256Hex(v2Bytes);
        final slipBytes = buildZip({
          'manifest.json': utf8.encode(jsonEncode({
            'id': 'local-file-app',
            'name': 'Local local-file-app',
            'version': '2.0.0',
            'layer': 'secondmod',
            'format': 'web.BDM',
            'entry': 'index.html',
          })),
          '../escape.txt': utf8.encode('ZIP_SLIP_FILE_ATTACK'),
        });

        final v1File = File('${tempDir.path}/local-file-app-v1.web.BDM')
          ..writeAsBytesSync(v1Bytes);
        final v2File = File('${tempDir.path}/local-file-app-v2.web.BDM')
          ..writeAsBytesSync(v2Bytes);
        final slipFile = File('${tempDir.path}/local-file-app-bad.web.BDM')
          ..writeAsBytesSync(slipBytes);

        final httpClient = MockClient((req) async {
          if (req.url.toString().contains('registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T09:00:00Z',
              'modules': [
                {
                  'id': 'local-file-app',
                  'name': 'Local local-file-app',
                  'version': '2.0.0',
                  'layer': 'secondmod',
                  'format': 'web.BDM',
                  'entry': 'index.html',
                  'url': 'https://bdo.753210.xyz/mod/local-file-app-v2.web.BDM',
                  'sha256': v2Sha,
                },
              ],
            });
          }
          return http.Response('not found', 404);
        });

        final manager = BodockModuleManager()
          ..attachEvcRuntime(runtime)
          ..configureModuleHttpClientForTest(httpClient);
        addTearDown(manager.dispose);

        // Install v1 cleanly via real public installThirdPartyFromLocalFile()
        final installedV1 = await manager.installThirdPartyFromLocalFile(v1File.path);
        final modDirPath = installedV1.localPath!;
        expect(
          File('$modDirPath/index.html').readAsStringSync(),
          '<html><body>FILE_V1_TRUSTED</body></html>',
        );
        expect(abStore.getRecord('local-file-app')?.activeVersion, '1.0.0');
        expect(manager.getInstalled('local-file-app')?.version, '1.0.0');
        expect(manager.isModuleRunnable('local-file-app'), isTrue);

        // Populate availableUpdates via real checkAllUpdates()
        await manager.checkAllUpdates();
        expect(manager.getAvailableUpdate('local-file-app')?.version, '2.0.0');

        // Failure A: prefs.setString == false
        manager.persistInstalledOverride = (_, __) async => false;
        await expectLater(
          manager.installThirdPartyFromLocalFile(v2File.path),
          throwsA(isA<StateError>()),
        );
        expect(
          File('$modDirPath/index.html').readAsStringSync(),
          '<html><body>FILE_V1_TRUSTED</body></html>',
        );
        expect(abStore.getRecord('local-file-app')?.activeVersion, '1.0.0');
        expect(manager.getInstalled('local-file-app')?.version, '1.0.0');
        expect(manager.isModuleRunnable('local-file-app'), isTrue);
        expect(manager.getAvailableUpdate('local-file-app')?.version, '2.0.0');

        // Failure B: prefs throws exception
        manager.persistInstalledOverride =
            (_, __) async => throw Exception('simulated local file prefs failure');
        await expectLater(
          manager.installThirdPartyFromLocalFile(v2File.path),
          throwsA(isA<Exception>()),
        );
        expect(
          File('$modDirPath/index.html').readAsStringSync(),
          '<html><body>FILE_V1_TRUSTED</body></html>',
        );
        expect(abStore.getRecord('local-file-app')?.activeVersion, '1.0.0');
        expect(manager.getInstalled('local-file-app')?.version, '1.0.0');
        expect(manager.isModuleRunnable('local-file-app'), isTrue);
        expect(manager.getAvailableUpdate('local-file-app')?.version, '2.0.0');

        // Failure C: missing file and zip-slip file
        manager.persistInstalledOverride = null;
        await expectLater(
          manager.installThirdPartyFromLocalFile('${tempDir.path}/nonexistent.web.BDM'),
          throwsA(isA<Object>()),
        );
        await expectLater(
          manager.installThirdPartyFromLocalFile(slipFile.path),
          throwsA(isA<StateError>()),
        );
        expect(
          File('$modDirPath/index.html').readAsStringSync(),
          '<html><body>FILE_V1_TRUSTED</body></html>',
        );
        expect(abStore.getRecord('local-file-app')?.activeVersion, '1.0.0');
        expect(manager.getInstalled('local-file-app')?.version, '1.0.0');
        expect(manager.isModuleRunnable('local-file-app'), isTrue);
        expect(manager.getAvailableUpdate('local-file-app')?.version, '2.0.0');

        // Control: normal retry succeeds cleanly and updates disk + A/B slot + metadata
        final installedV2 = await manager.installThirdPartyFromLocalFile(v2File.path);
        expect(installedV2.version, '2.0.0');
        expect(
          File('$modDirPath/index.html').readAsStringSync(),
          '<html><body>FILE_V2_PROMOTED</body></html>',
        );
        expect(abStore.getRecord('local-file-app')?.activeVersion, '2.0.0');
        expect(manager.getInstalled('local-file-app')?.version, '2.0.0');
        expect(manager.isModuleRunnable('local-file-app'), isTrue);
        expect(manager.getAvailableUpdate('local-file-app'), isNull);

        // Verify zero leftover staging/backup/rollback_discard directories
        final leftovers = Directory(modDirPath).parent.listSync().where(
          (e) =>
              e.path.contains('.backup_') ||
              e.path.contains('.staging_') ||
              e.path.contains('.rollback_discard_'),
        );
        expect(leftovers, isEmpty);
      },
    );
  });

  group('16. Current main 32-module base + 37-module external snapshot merge vs offline fallback', () {
    test(
      'merges real repo 32-module hosting/bodock/store/registry.json with 37-module external snapshot into 38 modules + pending oobe, and falls back to 32 modules + oobe when external is offline',
      () async {
        SharedPreferences.setMockInitialValues({});

        // Load actual current-main registry from the repository (32 modules incl. pending oobe)
        final repoRegistryFile = File('../../hosting/bodock/store/registry.json');
        expect(repoRegistryFile.existsSync(), isTrue);
        final mainRegistryJson =
            jsonDecode(repoRegistryFile.readAsStringSync()) as Map<String, dynamic>;
        final mainModules =
            (mainRegistryJson['modules'] as List).cast<Map<String, dynamic>>();
        expect(mainModules.length, 32);
        expect(mainModules.any((m) => m['id'] == 'oobe' && m['pending'] == true), isTrue);

        // Construct external 37-module snapshot: 31 common (without oobe) + 6 external-only modules
        const externalOnlyIds = <String>[
          'class-routine-timer',
          'drive-manager',
          'files',
          'pdf-pen',
          'pomodoro-timer',
          'timer-web',
        ];
        final externalModules = <Map<String, dynamic>>[
          for (final m in mainModules)
            if (m['id'] != 'oobe') Map<String, dynamic>.from(m),
          for (final id in externalOnlyIds)
            {
              'id': id,
              'name': id,
              'version': '2.0.0',
              'layer': 'firstmod',
              'format': 'flutter.BDM',
              'url': 'https://bdo.753210.xyz/mod/$id.flutter.BDM',
              'sha256': _shaB,
              'entry': 'main.evc',
            },
        ];
        expect(externalModules.length, 37);
        expect(externalModules.any((m) => m['id'] == 'oobe'), isFalse);

        // Case A: Both current-main (32) and external (37) reachable -> 38 modules + pending oobe
        final bothReachableClient = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('Bodock/main/hosting/bodock/store/registry.json')) {
            return _jsonResp(mainRegistryJson);
          }
          if (url.contains('Bodock-store/main/registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T10:00:00Z',
              'modules': externalModules,
            });
          }
          return http.Response('not found', 404);
        });

        final mgrOnline = BodockModuleManager()
          ..configureModuleHttpClientForTest(bothReachableClient);
        addTearDown(mgrOnline.dispose);

        final mergedOnline = await mgrOnline.fetchRegistry(force: true);
        expect(mergedOnline.modules.length, 38);
        expect(mergedOnline.modules.any((m) => m.id == 'oobe' && m.isPending), isTrue);
        for (final extId in externalOnlyIds) {
          expect(mergedOnline.modules.any((m) => m.id == extId), isTrue);
        }

        // Case B: External mirror down (503) on current 32-module main -> 32 modules + pending oobe
        final externalOfflineClient = MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('Bodock/main/hosting/bodock/store/registry.json')) {
            return _jsonResp(mainRegistryJson);
          }
          return http.Response('service unavailable', 503);
        });

        final mgrOffline = BodockModuleManager()
          ..configureModuleHttpClientForTest(externalOfflineClient);
        addTearDown(mgrOffline.dispose);

        final fallbackOffline = await mgrOffline.fetchRegistry(force: true);
        expect(fallbackOffline.modules.length, 32);
        expect(fallbackOffline.modules.any((m) => m.id == 'oobe' && m.isPending), isTrue);
      },
    );
  });

  group('17. First-install rollback & user-uninstalled tombstone durability across restart (Bytes & LocalFile)', () {
    Uint8List buildWebBdmZip(String id, String version, String htmlBody) {
      final manifestBytes = utf8.encode(jsonEncode({
        'id': id,
        'name': 'First $id',
        'version': version,
        'layer': 'secondmod',
        'format': 'web.BDM',
        'entry': 'index.html',
      }));
      final htmlBytes = utf8.encode('<html><body>$htmlBody</body></html>');
      final archive = Archive()
        ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
        ..addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    for (final viaLocalFile in <bool>[false, true]) {
      final modeLabel = viaLocalFile ? 'installThirdPartyFromLocalFile' : 'installThirdPartyFromBytes';
      test(
        '$modeLabel first-install failure (prefs false, prefs exception, tombstone persist false) leaves zero disk/A-B residue and preserves durable uninstall tombstone across restart, then succeeds on retry',
        () async {
          TestWidgetsFlutterBinding.ensureInitialized();
          final moduleId = viaLocalFile ? 'first-file-app' : 'first-bytes-app';
          SharedPreferences.setMockInitialValues({
            'bodock_uninstalled_modules_v1': <String>[moduleId],
          });
          final tempDir = await Directory.systemTemp.createTemp('bodock_first_install_tx_');
          addTearDown(() async {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              null,
            );
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tempDir.path,
          );

          final abStore = BodockAbSlotStore(Directory('${tempDir.path}/ab_slots'));
          final bridge = BodockRootBridge();
          await abStore.init();
          await bridge.init();
          final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

          final v1Bytes = buildWebBdmZip(moduleId, '1.0.0', 'FIRST_V1_BODY');
          final v1File = File('${tempDir.path}/$moduleId-v1.web.BDM')
            ..writeAsBytesSync(v1Bytes);

          final manager = BodockModuleManager()..attachEvcRuntime(runtime);
          addTearDown(manager.dispose);
          await manager.loadLocalState();

          Future<BodockModuleManifest> runInstall() {
            if (viaLocalFile) {
              return manager.installThirdPartyFromLocalFile(v1File.path);
            }
            return manager.installThirdPartyFromBytes(
              v1Bytes,
              fileName: '$moduleId-v1.web.BDM',
            );
          }

          final modulesRoot = Directory('${tempDir.path}/bodock_modules');
          final expectedModDir = Directory('${modulesRoot.path}/$moduleId');

          // Case A: first-install prefs.setString == false
          manager.persistInstalledOverride = (_, __) async => false;
          await expectLater(runInstall(), throwsA(isA<StateError>()));
          expect(expectedModDir.existsSync(), isFalse);
          expect(abStore.getRecord(moduleId), isNull);
          expect(manager.getInstalled(moduleId), isNull);
          expect(manager.isModuleRunnable(moduleId), isFalse);
          // Durable tombstone MUST remain in SharedPreferences (surviving restart!)
          final prefsAfterA = await SharedPreferences.getInstance();
          expect(
            prefsAfterA.getStringList('bodock_uninstalled_modules_v1'),
            contains(moduleId),
          );

          // Case B: first-install prefs throws exception
          manager.persistInstalledOverride =
              (_, __) async => throw Exception('simulated first-install prefs exception');
          await expectLater(runInstall(), throwsA(isA<Exception>()));
          expect(expectedModDir.existsSync(), isFalse);
          expect(abStore.getRecord(moduleId), isNull);
          expect(manager.getInstalled(moduleId), isNull);
          final prefsAfterB = await SharedPreferences.getInstance();
          expect(
            prefsAfterB.getStringList('bodock_uninstalled_modules_v1'),
            contains(moduleId),
          );

          // Case C: installed prefs succeeds, but tombstone persistence fails -> full rollback!
          manager.persistInstalledOverride = null;
          manager.persistUninstalledOverride = (_, __) async => false;
          await expectLater(runInstall(), throwsA(isA<StateError>()));
          expect(expectedModDir.existsSync(), isFalse);
          expect(abStore.getRecord(moduleId), isNull);
          expect(manager.getInstalled(moduleId), isNull);
          // Simulate restart: new manager loads durable prefs -> still uninstalled & tombstone intact!
          final restarted = BodockModuleManager();
          addTearDown(restarted.dispose);
          await restarted.loadLocalState();
          expect(restarted.getInstalled(moduleId), isNull);
          final prefsAfterC = await SharedPreferences.getInstance();
          expect(
            prefsAfterC.getStringList('bodock_uninstalled_modules_v1'),
            contains(moduleId),
          );

          // Zero leftover temp directories
          if (modulesRoot.existsSync()) {
            final leftovers = modulesRoot.listSync().where(
              (e) =>
                  e.path.contains('.backup_') ||
                  e.path.contains('.staging_') ||
                  e.path.contains('.rollback_discard_'),
            );
            expect(leftovers, isEmpty);
          }

          // Case D: normal retry succeeds cleanly and durably removes tombstone
          manager.persistUninstalledOverride = null;
          final installed = await runInstall();
          expect(installed.version, '1.0.0');
          expect(expectedModDir.existsSync(), isTrue);
          expect(
            File('${expectedModDir.path}/index.html').readAsStringSync(),
            '<html><body>FIRST_V1_BODY</body></html>',
          );
          expect(abStore.getRecord(moduleId)?.activeVersion, '1.0.0');
          expect(manager.getInstalled(moduleId)?.version, '1.0.0');
          expect(manager.isModuleRunnable(moduleId), isTrue);
          final prefsAfterD = await SharedPreferences.getInstance();
          expect(
            prefsAfterD.getStringList('bodock_uninstalled_modules_v1') ?? const <String>[],
            isNot(contains(moduleId)),
          );
        },
      );
    }
  });

  group('18. Post-backup-move mid-swap filesystem failure rollback (Bytes & LocalFile)', () {
    Uint8List buildWebBdmZip(String id, String version, String htmlBody) {
      final manifestBytes = utf8.encode(jsonEncode({
        'id': id,
        'name': 'MidSwap $id',
        'version': version,
        'layer': 'secondmod',
        'format': 'web.BDM',
        'entry': 'index.html',
      }));
      final htmlBytes = utf8.encode('<html><body>$htmlBody</body></html>');
      final archive = Archive()
        ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
        ..addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    for (final viaLocalFile in <bool>[false, true]) {
      final modeLabel = viaLocalFile ? 'installThirdPartyFromLocalFile' : 'installThirdPartyFromBytes';
      test(
        '$modeLabel restores exact prior disk bytes, A/B slot, metadata, runnable state & availableUpdates when real stagingDir.rename fails AFTER modDir was moved to backupDir, then succeeds on retry',
        () async {
          TestWidgetsFlutterBinding.ensureInitialized();
          SharedPreferences.setMockInitialValues({});
          final tempDir = await Directory.systemTemp.createTemp('bodock_midswap_tx_');
          addTearDown(() async {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              null,
            );
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tempDir.path,
          );

          final abStore = BodockAbSlotStore(Directory('${tempDir.path}/ab_slots'));
          final bridge = BodockRootBridge();
          await abStore.init();
          await bridge.init();
          final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

          final moduleId = viaLocalFile ? 'midswap-file-app' : 'midswap-bytes-app';
          final v1Bytes = buildWebBdmZip(moduleId, '1.0.0', 'MIDSWAP_V1_ORIGINAL');
          final v2Bytes = buildWebBdmZip(moduleId, '2.0.0', 'MIDSWAP_V2_NEW');
          final v2Sha = BodockModuleCrypto.sha256Hex(v2Bytes);
          final v1File = File('${tempDir.path}/$moduleId-v1.web.BDM')
            ..writeAsBytesSync(v1Bytes);
          final v2File = File('${tempDir.path}/$moduleId-v2.web.BDM')
            ..writeAsBytesSync(v2Bytes);

          final httpClient = MockClient((req) async {
            if (req.url.toString().contains('registry.json')) {
              return _jsonResp({
                'schemaVersion': 3,
                'generatedAt': '2027-01-01T09:00:00Z',
                'modules': [
                  {
                    'id': moduleId,
                    'name': 'MidSwap $moduleId',
                    'version': '2.0.0',
                    'layer': 'secondmod',
                    'format': 'web.BDM',
                    'entry': 'index.html',
                    'url': 'https://bdo.753210.xyz/mod/$moduleId-v2.web.BDM',
                    'sha256': v2Sha,
                  },
                ],
              });
            }
            return http.Response('not found', 404);
          });

          final manager = BodockModuleManager()
            ..attachEvcRuntime(runtime)
            ..configureModuleHttpClientForTest(httpClient);
          addTearDown(manager.dispose);

          Future<BodockModuleManifest> installPkg(Uint8List bytes, File file, String name) {
            if (viaLocalFile) {
              return manager.installThirdPartyFromLocalFile(file.path);
            }
            return manager.installThirdPartyFromBytes(bytes, fileName: name);
          }

          final installedV1 = await installPkg(v1Bytes, v1File, '$moduleId-v1.web.BDM');
          final modDirPath = installedV1.localPath!;
          await manager.checkAllUpdates();
          expect(manager.getAvailableUpdate(moduleId)?.version, '2.0.0');

          // Inject REAL post-backup-move filesystem failure:
          // Verify modDir was ALREADY moved to backupDir, then delete stagingDir so
          // the real `await stagingDir.rename(modDir.path)` throws FileSystemException.
          var hookObservedBackupMoved = false;
          manager.beforeStagingSwapForTest = (id, stagingDir, modDir, backupDir) async {
            if (backupDir != null && backupDir.existsSync() && !modDir.existsSync()) {
              hookObservedBackupMoved = true;
            }
            await stagingDir.delete(recursive: true);
          };

          await expectLater(
            installPkg(v2Bytes, v2File, '$moduleId-v2.web.BDM'),
            throwsA(isA<FileSystemException>()),
          );
          expect(hookObservedBackupMoved, isTrue);

          // Exact prior disk bytes, A/B slot, metadata, runnable state & availableUpdates restored!
          expect(
            File('$modDirPath/index.html').readAsStringSync(),
            '<html><body>MIDSWAP_V1_ORIGINAL</body></html>',
          );
          expect(abStore.getRecord(moduleId)?.activeVersion, '1.0.0');
          expect(manager.getInstalled(moduleId)?.version, '1.0.0');
          expect(manager.isModuleRunnable(moduleId), isTrue);
          expect(manager.getAvailableUpdate(moduleId)?.version, '2.0.0');
          final leftovers = Directory(modDirPath).parent.listSync().where(
            (e) =>
                e.path.contains('.backup_') ||
                e.path.contains('.staging_') ||
                e.path.contains('.rollback_discard_'),
          );
          expect(leftovers, isEmpty);

          // Retry succeeds cleanly once filesystem obstacle is cleared
          manager.beforeStagingSwapForTest = null;
          final installedV2 = await installPkg(v2Bytes, v2File, '$moduleId-v2.web.BDM');
          expect(installedV2.version, '2.0.0');
          expect(
            File('$modDirPath/index.html').readAsStringSync(),
            '<html><body>MIDSWAP_V2_NEW</body></html>',
          );
          expect(abStore.getRecord(moduleId)?.activeVersion, '2.0.0');
          expect(manager.getInstalled(moduleId)?.version, '2.0.0');
          expect(manager.getAvailableUpdate(moduleId), isNull);
        },
      );
    }
  });

  group('19. Web installThirdPartyFromBytes durable save failure & prefs rollback (first install + upgrade + retry)', () {
    Uint8List buildWebBdmZip(String id, String version, String htmlBody) {
      final manifestBytes = utf8.encode(jsonEncode({
        'id': id,
        'name': 'Web $id',
        'version': version,
        'layer': 'secondmod',
        'format': 'web.BDM',
        'entry': 'index.html',
      }));
      final htmlBytes = utf8.encode('<html><body>$htmlBody</body></html>');
      final archive = Archive()
        ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
        ..addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test(
      'restores prior web package, A/B slot, metadata, availableUpdates & durable tombstone on web save false/exception and prefs failure for both first install and upgrade, and verifies web platform never mutates _memModPackages before durable write',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const moduleId = 'web-tx-app';
        SharedPreferences.setMockInitialValues({
          'bodock_uninstalled_modules_v1': <String>[moduleId],
        });
        final tempDir = await Directory.systemTemp.createTemp('bodock_web_tx_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final abStore = BodockAbSlotStore(Directory('${tempDir.path}/ab_slots'));
        final bridge = BodockRootBridge();
        await abStore.init();
        await bridge.init();
        final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

        final v1Bytes = buildWebBdmZip(moduleId, '1.0.0', 'WEB_V1_TRUSTED');
        final v2Bytes = buildWebBdmZip(moduleId, '2.0.0', 'WEB_V2_PROMOTED');
        final v2Sha = BodockModuleCrypto.sha256Hex(v2Bytes);

        final httpClient = MockClient((req) async {
          if (req.url.toString().contains('registry.json')) {
            return _jsonResp({
              'schemaVersion': 3,
              'generatedAt': '2027-01-01T09:00:00Z',
              'modules': [
                {
                  'id': moduleId,
                  'name': 'Web $moduleId',
                  'version': '2.0.0',
                  'layer': 'secondmod',
                  'format': 'web.BDM',
                  'entry': 'index.html',
                  'url': 'https://bdo.753210.xyz/mod/$moduleId-v2.web.BDM',
                  'sha256': v2Sha,
                },
              ],
            });
          }
          return http.Response('not found', 404);
        });

        // Simulated browser storage (L1 memory + durable IDB/localStorage)
        final webStore = <String, String>{};
        var saveMode = 'ok'; // 'ok' | 'false_dirty' | 'throw_dirty'

        final manager = BodockModuleManager()
          ..attachEvcRuntime(runtime)
          ..configureModuleHttpClientForTest(httpClient)
          ..forceWebInstallPathForTest = true;
        manager.webLoadModulePackageOverride = (id) async => webStore[id];
        manager.webDeleteModulePackageOverride = (id) async {
          webStore.remove(id);
          return true;
        };
        manager.webSaveModulePackageOverride = (id, payload) async {
          if (saveMode == 'false_dirty') {
            // Simulate a partial dirty write before returning false -> rollback MUST clean it up!
            webStore[id] = payload;
            return false;
          }
          if (saveMode == 'throw_dirty') {
            webStore[id] = payload;
            throw Exception('simulated IndexedDB/localStorage write exception');
          }
          webStore[id] = payload;
          return true;
        };
        addTearDown(manager.dispose);
        await manager.loadLocalState();

        // === Phase 1: First install failures (must leave ZERO leftover web package & preserve tombstone) ===
        saveMode = 'false_dirty';
        await expectLater(
          manager.installThirdPartyFromBytes(v1Bytes, fileName: '$moduleId-v1.web.BDM'),
          throwsA(isA<StateError>()),
        );
        expect(webStore.containsKey(moduleId), isFalse);
        expect(abStore.getRecord(moduleId), isNull);
        expect(manager.getInstalled(moduleId), isNull);
        expect(
          (await SharedPreferences.getInstance()).getStringList('bodock_uninstalled_modules_v1'),
          contains(moduleId),
        );

        saveMode = 'throw_dirty';
        await expectLater(
          manager.installThirdPartyFromBytes(v1Bytes, fileName: '$moduleId-v1.web.BDM'),
          throwsA(isA<Exception>()),
        );
        expect(webStore.containsKey(moduleId), isFalse);
        expect(abStore.getRecord(moduleId), isNull);
        expect(manager.getInstalled(moduleId), isNull);

        saveMode = 'ok';
        manager.persistInstalledOverride = (_, __) async => false;
        await expectLater(
          manager.installThirdPartyFromBytes(v1Bytes, fileName: '$moduleId-v1.web.BDM'),
          throwsA(isA<StateError>()),
        );
        expect(webStore.containsKey(moduleId), isFalse);
        expect(abStore.getRecord(moduleId), isNull);
        expect(manager.getInstalled(moduleId), isNull);
        expect(
          (await SharedPreferences.getInstance()).getStringList('bodock_uninstalled_modules_v1'),
          contains(moduleId),
        );

        // First install succeeds cleanly on retry
        manager.persistInstalledOverride = null;
        final installedV1 = await manager.installThirdPartyFromBytes(
          v1Bytes,
          fileName: '$moduleId-v1.web.BDM',
        );
        expect(installedV1.version, '1.0.0');
        final v1StoredPayload = webStore[moduleId];
        expect(v1StoredPayload, isNotNull);
        expect(v1StoredPayload, contains('WEB_V1_TRUSTED'));
        expect(abStore.getRecord(moduleId)?.activeVersion, '1.0.0');
        expect(
          (await SharedPreferences.getInstance()).getStringList('bodock_uninstalled_modules_v1') ?? const <String>[],
          isNot(contains(moduleId)),
        );

        // Populate availableUpdates (2.0.0)
        await manager.checkAllUpdates();
        expect(manager.getAvailableUpdate(moduleId)?.version, '2.0.0');

        // === Phase 2: Upgrade over v1 failures (must restore exact v1 web package + A/B + metadata + availableUpdates) ===
        var failNextSaveOnce = true;
        manager.webSaveModulePackageOverride = (id, payload) async {
          if (failNextSaveOnce) {
            failNextSaveOnce = false;
            webStore[id] = payload; // dirty write
            return false;
          }
          webStore[id] = payload;
          return true;
        };
        await expectLater(
          manager.installThirdPartyFromBytes(v2Bytes, fileName: '$moduleId-v2.web.BDM'),
          throwsA(isA<StateError>()),
        );
        expect(webStore[moduleId], v1StoredPayload);
        expect(abStore.getRecord(moduleId)?.activeVersion, '1.0.0');
        expect(manager.getInstalled(moduleId)?.version, '1.0.0');
        expect(manager.getAvailableUpdate(moduleId)?.version, '2.0.0');

        // Upgrade throws once on candidate save -> rollback restores exact v1
        var throwNextSaveOnce = true;
        manager.webSaveModulePackageOverride = (id, payload) async {
          if (throwNextSaveOnce) {
            throwNextSaveOnce = false;
            webStore[id] = payload; // dirty write
            throw Exception('transient IDB error');
          }
          webStore[id] = payload;
          return true;
        };
        await expectLater(
          manager.installThirdPartyFromBytes(v2Bytes, fileName: '$moduleId-v2.web.BDM'),
          throwsA(isA<Exception>()),
        );
        expect(webStore[moduleId], v1StoredPayload);
        expect(abStore.getRecord(moduleId)?.activeVersion, '1.0.0');
        expect(manager.getInstalled(moduleId)?.version, '1.0.0');
        expect(manager.getAvailableUpdate(moduleId)?.version, '2.0.0');

        // Upgrade save succeeds, then prefs.setString == false -> rollback restores exact v1
        manager.persistInstalledOverride = (_, __) async => false;
        await expectLater(
          manager.installThirdPartyFromBytes(v2Bytes, fileName: '$moduleId-v2.web.BDM'),
          throwsA(isA<StateError>()),
        );
        expect(webStore[moduleId], v1StoredPayload);
        expect(abStore.getRecord(moduleId)?.activeVersion, '1.0.0');
        expect(manager.getInstalled(moduleId)?.version, '1.0.0');
        expect(manager.getAvailableUpdate(moduleId)?.version, '2.0.0');

        // Retry succeeds cleanly to v2
        manager.persistInstalledOverride = null;
        final installedV2 = await manager.installThirdPartyFromBytes(
          v2Bytes,
          fileName: '$moduleId-v2.web.BDM',
        );
        expect(installedV2.version, '2.0.0');
        expect(webStore[moduleId], contains('WEB_V2_PROMOTED'));
        expect(abStore.getRecord(moduleId)?.activeVersion, '2.0.0');
        expect(manager.getInstalled(moduleId)?.version, '2.0.0');
        expect(manager.getAvailableUpdate(moduleId), isNull);

        // Static invariant: bodock_web_platform_web.dart delegates to BodockWebPackageStoreEngine,
        // which only writes memCache[moduleId] AFTER persistedDurably == true.
        final webPlatSrc = File('lib/src/runtime/bodock_web_platform_web.dart').readAsStringSync();
        expect(webPlatSrc, contains('_webModPackageStoreEngine.save(moduleId, payload)'));
        final engineSrc = File('lib/src/runtime/bodock_web_package_store_engine.dart').readAsStringSync();
        final fnStart = engineSrc.indexOf('Future<bool> save(');
        final fnEnd = engineSrc.indexOf('Future<String?> load(', fnStart);
        final fnBody = engineSrc.substring(fnStart, fnEnd);
        final idbPutIdx = fnBody.indexOf('await idbPut(moduleId, payload)');
        final memWriteIdx = fnBody.indexOf('memCache[moduleId] = payload');
        expect(idbPutIdx, greaterThan(0));
        expect(memWriteIdx, greaterThan(idbPutIdx));
      },
    );
  });

  group('20. Concurrent multi-module commit serialization & scoped rollback (A fails while B succeeds or uninstalls)', () {
    Uint8List buildWebBdmZip(String id, String version, String htmlBody) {
      final manifestBytes = utf8.encode(jsonEncode({
        'id': id,
        'name': 'Conc $id',
        'version': version,
        'layer': 'secondmod',
        'format': 'web.BDM',
        'entry': 'index.html',
      }));
      final htmlBytes = utf8.encode('<html><body>$htmlBody</body></html>');
      final archive = Archive()
        ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
        ..addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test(
      'module A failing in tombstone persist does not clobber concurrent module B install success in memory, prefs, or after restart',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({
          'bodock_uninstalled_modules_v1': <String>['conc-a'],
        });
        final tempDir = await Directory.systemTemp.createTemp('bodock_conc_ab_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        await manager.loadLocalState();

        final aBytes = buildWebBdmZip('conc-a', '1.0.0', 'CONC_A_BODY');
        final bBytes = buildWebBdmZip('conc-b', '1.0.0', 'CONC_B_BODY');

        // Hold module A inside _persistUserUninstalledIds using a Completer,
        // launch module B concurrently, then fail module A.
        final aEnteredTombstonePersist = Completer<void>();
        final releaseATombstonePersist = Completer<bool>();
        manager.persistUninstalledOverride = (key, ids) async {
          if (!aEnteredTombstonePersist.isCompleted) {
            aEnteredTombstonePersist.complete();
            return releaseATombstonePersist.future;
          }
          final prefs = await SharedPreferences.getInstance();
          return prefs.setStringList(key, ids);
        };

        final futureA = manager.installThirdPartyFromBytes(
          aBytes,
          fileName: 'conc-a.web.BDM',
        );
        await aEnteredTombstonePersist.future;

        // Deterministic barrier: wait until B actually enters the state-commit wait queue behind A
        final bQueuedOnStateCommit = Completer<void>();
        manager.onStateCommitQueuedForTest = () {
          if (!bQueuedOnStateCommit.isCompleted) {
            bQueuedOnStateCommit.complete();
          }
        };

        // Start module B concurrently while A is blocked in commit/persist
        final futureB = manager.installThirdPartyFromBytes(
          bBytes,
          fileName: 'conc-b.web.BDM',
        );
        await bQueuedOnStateCommit.future;

        // Fail module A's tombstone persist ONLY after B is proven queued on the commit lock
        releaseATombstonePersist.complete(false);

        await expectLater(futureA, throwsA(isA<StateError>()));
        final installedB = await futureB;
        expect(installedB.id, 'conc-b');
        expect(installedB.version, '1.0.0');

        // In-memory invariants: A rolled back, B intact
        expect(manager.getInstalled('conc-a'), isNull);
        expect(manager.getInstalled('conc-b')?.version, '1.0.0');
        expect(manager.isModuleRunnable('conc-b'), isTrue);

        // Restart invariants: B durably persisted, A still absent + tombstone intact
        final restarted = BodockModuleManager();
        addTearDown(restarted.dispose);
        await restarted.loadLocalState();
        expect(restarted.getInstalled('conc-a'), isNull);
        expect(restarted.getInstalled('conc-b')?.version, '1.0.0');
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getStringList('bodock_uninstalled_modules_v1'),
          contains('conc-a'),
        );
      },
    );

    test(
      'module A failing in tombstone persist does not clobber concurrent module B uninstallModule tombstone in memory, prefs, or after restart',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({
          'bodock_uninstalled_modules_v1': <String>['conc-a2'],
        });
        final tempDir = await Directory.systemTemp.createTemp('bodock_conc_uninst_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        await manager.loadLocalState();

        // Pre-install conc-b2 cleanly
        final bBytes = buildWebBdmZip('conc-b2', '1.0.0', 'CONC_B2_BODY');
        await manager.installThirdPartyFromBytes(bBytes, fileName: 'conc-b2.web.BDM');
        expect(manager.getInstalled('conc-b2')?.version, '1.0.0');

        final aBytes = buildWebBdmZip('conc-a2', '1.0.0', 'CONC_A2_BODY');
        final aEnteredTombstonePersist = Completer<void>();
        final releaseATombstonePersist = Completer<bool>();
        manager.persistUninstalledOverride = (key, ids) async {
          if (!aEnteredTombstonePersist.isCompleted) {
            aEnteredTombstonePersist.complete();
            return releaseATombstonePersist.future;
          }
          final prefs = await SharedPreferences.getInstance();
          return prefs.setStringList(key, ids);
        };

        final futureA = manager.installThirdPartyFromBytes(
          aBytes,
          fileName: 'conc-a2.web.BDM',
        );
        await aEnteredTombstonePersist.future;

        // Deterministic barrier: wait until uninstall(conc-b2) actually queues behind A's commit lock
        final bUninstallQueued = Completer<void>();
        manager.onStateCommitQueuedForTest = () {
          if (!bUninstallQueued.isCompleted) {
            bUninstallQueued.complete();
          }
        };

        // Concurrently uninstall conc-b2 while conc-a2 is in commit/persist
        final futureUninstallB = manager.uninstallModule('conc-b2');
        await bUninstallQueued.future;

        // Fail conc-a2 ONLY after B's uninstall is proven queued on the commit lock
        releaseATombstonePersist.complete(false);

        await expectLater(futureA, throwsA(isA<StateError>()));
        await futureUninstallB;

        // Both conc-a2 and conc-b2 must be uninstalled and tombstoned across restart
        final restarted = BodockModuleManager();
        addTearDown(restarted.dispose);
        await restarted.loadLocalState();
        expect(restarted.getInstalled('conc-a2'), isNull);
        expect(restarted.getInstalled('conc-b2'), isNull);
        final prefs = await SharedPreferences.getInstance();
        final tombstones = prefs.getStringList('bodock_uninstalled_modules_v1') ?? const <String>[];
        expect(tombstones, containsAll(<String>['conc-a2', 'conc-b2']));
      },
    );
  });

  group('21. Rollback failure -> explicit BodockModuleRecoveryRequiredException + durable recovery journal (Web & Native)', () {
    Uint8List buildWebBdmZip(String id, String version, String htmlBody) {
      final manifestBytes = utf8.encode(jsonEncode({
        'id': id,
        'name': 'RbFail $id',
        'version': version,
        'layer': 'secondmod',
        'format': 'web.BDM',
        'entry': 'index.html',
      }));
      final htmlBytes = utf8.encode('<html><body>$htmlBody</body></html>');
      final archive = Archive()
        ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
        ..addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test(
      'Web first-install rollback delete failure & upgrade re-save failure throw BodockModuleRecoveryRequiredException, block isModuleRunnable, persist recovery journal, and reconcile on restart',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final webStore = <String, String>{};

        final manager = BodockModuleManager()..forceWebInstallPathForTest = true;
        addTearDown(manager.dispose);
        manager.webLoadModulePackageOverride = (id) async => webStore[id];
        manager.webSaveModulePackageOverride = (id, payload) async {
          webStore[id] = payload;
          return true;
        };
        // Simulate IDB delete returning false during first-install rollback!
        manager.webDeleteModulePackageOverride = (id) async => false;
        manager.persistInstalledOverride = (_, __) async => false;

        final v1Bytes = buildWebBdmZip('web-rb-fail', '1.0.0', 'WEB_RB_V1');
        await expectLater(
          manager.installThirdPartyFromBytes(v1Bytes, fileName: 'web-rb-fail-v1.web.BDM'),
          throwsA(
            isA<BodockModuleRecoveryRequiredException>()
                .having((e) => e.action, 'action', 'delete_candidate'),
          ),
        );
        expect(manager.isModuleNeedingRecovery('web-rb-fail'), isTrue);
        expect(manager.isModuleRunnable('web-rb-fail'), isFalse);
        expect(manager.getInstalled('web-rb-fail'), isNull);

        // Simulate restart once web delete recovers -> startup reconciliation cleans candidate & clears journal
        final restarted = BodockModuleManager()..forceWebInstallPathForTest = true;
        addTearDown(restarted.dispose);
        restarted.webDeleteModulePackageOverride = (id) async {
          webStore.remove(id);
          return true;
        };
        await restarted.loadLocalState();
        expect(webStore.containsKey('web-rb-fail'), isFalse);
        expect(restarted.isModuleNeedingRecovery('web-rb-fail'), isFalse);

        // Now test upgrade rollback re-save failure (saveWebPkg returns false on rollback)
        restarted.webLoadModulePackageOverride = (id) async => webStore[id];
        var saveCount = 0;
        restarted.webSaveModulePackageOverride = (id, payload) async {
          saveCount++;
          if (saveCount == 3) {
            // 1st = v1 install, 2nd = v2 candidate save, 3rd = rollback re-save of v1 -> FAIL!
            return false;
          }
          webStore[id] = payload;
          return true;
        };
        await restarted.installThirdPartyFromBytes(v1Bytes, fileName: 'web-rb-fail-v1.web.BDM');
        expect(restarted.getInstalled('web-rb-fail')?.version, '1.0.0');

        restarted.persistInstalledOverride = (_, __) async => false;
        final v2Bytes = buildWebBdmZip('web-rb-fail', '2.0.0', 'WEB_RB_V2');
        await expectLater(
          restarted.installThirdPartyFromBytes(v2Bytes, fileName: 'web-rb-fail-v2.web.BDM'),
          throwsA(
            isA<BodockModuleRecoveryRequiredException>()
                .having((e) => e.action, 'action', 'restore_web_package'),
          ),
        );
        expect(restarted.isModuleNeedingRecovery('web-rb-fail'), isTrue);
        expect(restarted.isModuleRunnable('web-rb-fail'), isFalse);
      },
    );

    test(
      'Native backup restore failure throws BodockModuleRecoveryRequiredException, marks recovery journal, blocks isModuleRunnable, and reconciles backup->modDir on restart',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bodock_native_rbfail_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final v1Bytes = buildWebBdmZip('native-rb-fail', '1.0.0', 'NATIVE_RB_V1');
        final v2Bytes = buildWebBdmZip('native-rb-fail', '2.0.0', 'NATIVE_RB_V2');
        final v1File = File('${tempDir.path}/native-rb-fail-v1.web.BDM')
          ..writeAsBytesSync(v1Bytes);
        final v2File = File('${tempDir.path}/native-rb-fail-v2.web.BDM')
          ..writeAsBytesSync(v2Bytes);

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        final installedV1 = await manager.installThirdPartyFromLocalFile(v1File.path);
        final modDirPath = installedV1.localPath!;

        // Inject BOTH prefs commit failure AND backupDir.rename restore failure!
        manager.persistInstalledOverride = (_, __) async => false;
        manager.beforeDiskRollbackRestoreForTest = (id, modDir, backupDir) async {
          throw FileSystemException('Simulated locked disk during backup restore', modDir.path);
        };

        await expectLater(
          manager.installThirdPartyFromLocalFile(v2File.path),
          throwsA(
            isA<BodockModuleRecoveryRequiredException>()
                .having((e) => e.action, 'action', 'restore_backup'),
          ),
        );
        expect(manager.isModuleNeedingRecovery('native-rb-fail'), isTrue);
        expect(manager.isModuleRunnable('native-rb-fail'), isFalse);
        expect(Directory(modDirPath).existsSync(), isFalse);

        // Simulate restart -> loadLocalState() reconciles recovery journal and restores backupDir -> modDir!
        final restarted = BodockModuleManager();
        addTearDown(restarted.dispose);
        await restarted.loadLocalState();
        expect(restarted.isModuleNeedingRecovery('native-rb-fail'), isFalse);
        expect(Directory(modDirPath).existsSync(), isTrue);
        expect(
          File('$modDirPath/index.html').readAsStringSync(),
          '<html><body>NATIVE_RB_V1</body></html>',
        );
        expect(restarted.getInstalled('native-rb-fail')?.version, '1.0.0');
        expect(restarted.isModuleRunnable('native-rb-fail'), isTrue);
      },
    );
  });

  group('22. Public uninstallModule tombstone across restart & web IDB transaction/fallback invariants', () {
    test(
      'public uninstallModule persists tombstone across restart and removes disk files',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bodock_public_uninst_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final manifestBytes = utf8.encode(jsonEncode({
          'id': 'pub-uninst-app',
          'name': 'Public Uninstall App',
          'version': '1.0.0',
          'layer': 'secondmod',
          'format': 'web.BDM',
          'entry': 'index.html',
        }));
        final htmlBytes = utf8.encode('<html><body>PUB_UNINST</body></html>');
        final archive = Archive()
          ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
          ..addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));
        final bytes = Uint8List.fromList(ZipEncoder().encode(archive));

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        final installed = await manager.installThirdPartyFromBytes(
          bytes,
          fileName: 'pub-uninst-app.web.BDM',
        );
        final modDir = Directory(installed.localPath!);
        expect(modDir.existsSync(), isTrue);

        await manager.uninstallModule('pub-uninst-app');
        expect(modDir.existsSync(), isFalse);
        expect(manager.getInstalled('pub-uninst-app'), isNull);

        // Restart check
        final restarted = BodockModuleManager();
        addTearDown(restarted.dispose);
        await restarted.loadLocalState();
        expect(restarted.getInstalled('pub-uninst-app'), isNull);
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getStringList('bodock_uninstalled_modules_v1'),
          contains('pub-uninst-app'),
        );
      },
    );

    test(
      'bodock_web_platform_web.dart waits for IDB transaction oncomplete/onabort/onerror and prioritizes non-marker localStorage fallback over stale IDB',
      () {
        final webPlatSrc = File('lib/src/runtime/bodock_web_platform_web.dart').readAsStringSync();

        // 1. _idbWaitForTransaction hooks oncomplete, onabort, onerror, req.onerror
        expect(webPlatSrc, contains('Future<bool> _idbWaitForTransaction('));
        expect(webPlatSrc, contains("txn['oncomplete']"));
        expect(webPlatSrc, contains("txn['onabort']"));
        expect(webPlatSrc, contains("txn['onerror']"));
        expect(webPlatSrc, contains("req['onerror']"));

        // 2. Both _idbPut and _idbDelete await _idbWaitForTransaction (not _idbRequestToFuture)
        final putStart = webPlatSrc.indexOf('Future<bool> _idbPut(');
        final putEnd = webPlatSrc.indexOf('Future<String?> _idbGet(', putStart);
        final putBody = webPlatSrc.substring(putStart, putEnd);
        expect(putBody, contains('_idbWaitForTransaction(txn, req)'));
        expect(putBody, isNot(contains('_idbRequestToFuture')));

        final delStart = webPlatSrc.indexOf('Future<bool> _idbDelete(');
        final delEnd = webPlatSrc.indexOf('Future<List<String>> _idbListKeys(', delStart);
        final delBody = webPlatSrc.substring(delStart, delEnd);
        expect(delBody, contains('_idbWaitForTransaction(txn, req)'));
        expect(delBody, isNot(contains('_idbRequestToFuture')));

        // 3. bodockWebLoadModulePackage delegates to engine which checks localStorage non-marker fallback BEFORE idbGet
        expect(webPlatSrc, contains('_webModPackageStoreEngine.load(moduleId)'));
        final engineSrc = File('lib/src/runtime/bodock_web_package_store_engine.dart').readAsStringSync();
        final loadStart = engineSrc.indexOf('Future<String?> load(');
        final loadEnd = engineSrc.indexOf('Future<bool> delete(', loadStart);
        final loadBody = engineSrc.substring(loadStart, loadEnd);
        final lsIdx = loadBody.indexOf('lsGet(');
        final idbGetIdx = loadBody.indexOf('await idbGet(moduleId)');
        expect(lsIdx, greaterThan(0));
        expect(idbGetIdx, greaterThan(lsIdx));
      },
    );
  });

  group('23. Write-ahead recovery journal fail-closed write/clear, stale delete_candidate guard & malformed JSON resilience', () {
    Uint8List buildWebBdmZip(String id, String version, String htmlBody) {
      final manifestBytes = utf8.encode(jsonEncode({
        'id': id,
        'name': 'Wal $id',
        'version': version,
        'layer': 'secondmod',
        'format': 'web.BDM',
        'entry': 'index.html',
      }));
      final htmlBytes = utf8.encode('<html><body>$htmlBody</body></html>');
      final archive = Archive()
        ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
        ..addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test(
      'WAL write failure aborts before mutating disk; post-rollback journal write failure still recovers via pre-written WAL; journal clear failure fails closed; stale delete_candidate never deletes live reinstall; malformed journal never crashes startup',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bodock_wal_tx_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final v1Bytes = buildWebBdmZip('wal-app', '1.0.0', 'WAL_V1_TRUSTED');
        final v2Bytes = buildWebBdmZip('wal-app', '2.0.0', 'WAL_V2_CANDIDATE');

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        final v1Installed = await manager.installThirdPartyFromBytes(
          v1Bytes,
          fileName: 'wal-app-v1.web.BDM',
        );
        final modDirPath = v1Installed.localPath!;
        expect(File('$modDirPath/index.html').readAsStringSync(), contains('WAL_V1_TRUSTED'));

        // Case A: WAL write returns false BEFORE disk swap -> aborts fail-closed with zero disk mutation
        manager.persistRecoveryJournalOverride = (_, __) async => false;
        await expectLater(
          manager.installThirdPartyFromBytes(v2Bytes, fileName: 'wal-app-v2.web.BDM'),
          throwsA(isA<StateError>()),
        );
        expect(File('$modDirPath/index.html').readAsStringSync(), contains('WAL_V1_TRUSTED'));
        expect(manager.getInstalled('wal-app')?.version, '1.0.0');
        expect(manager.isModuleNeedingRecovery('wal-app'), isFalse);

        // Case B: Journal clear fails (returns false) during commit -> commit fails closed & rolls back v2 -> v1!
        var journalCalls = 0;
        manager.persistRecoveryJournalOverride = (key, encoded) async {
          journalCalls++;
          final prefs = await SharedPreferences.getInstance();
          if (encoded == null) {
            return false;
          }
          return prefs.setString(key, encoded);
        };
        await expectLater(
          manager.installThirdPartyFromBytes(v2Bytes, fileName: 'wal-app-v2.web.BDM'),
          throwsA(isA<StateError>()),
        );
        expect(journalCalls, greaterThanOrEqualTo(2));
        expect(File('$modDirPath/index.html').readAsStringSync(), contains('WAL_V1_TRUSTED'));
        expect(manager.getInstalled('wal-app')?.version, '1.0.0');

        // Case C: WAL write succeeds, then prefs commit fails, disk restore fails, AND journal update ALSO returns false!
        // Pre-written durable pending_install WAL in SharedPreferences MUST still recover v1 on restart!
        manager.persistRecoveryJournalOverride = (key, encoded) async {
          final prefs = await SharedPreferences.getInstance();
          if (encoded != null && encoded.contains('"pending_install"')) {
            return prefs.setString(key, encoded);
          }
          return false;
        };
        manager.persistInstalledOverride = (_, __) async => false;
        manager.beforeDiskRollbackRestoreForTest = (_, modDir, __) async {
          throw FileSystemException('Locked disk during backup restore', modDir.path);
        };
        await expectLater(
          manager.installThirdPartyFromBytes(v2Bytes, fileName: 'wal-app-v2.web.BDM'),
          throwsA(isA<BodockModuleRecoveryRequiredException>()),
        );
        expect(Directory(modDirPath).existsSync(), isFalse);

        // Simulate crash/restart: loadLocalState reads pre-written pending_install WAL and restores backup -> modDir!
        final restarted = BodockModuleManager();
        addTearDown(restarted.dispose);
        await restarted.loadLocalState();
        expect(restarted.isModuleNeedingRecovery('wal-app'), isFalse);
        expect(Directory(modDirPath).existsSync(), isTrue);
        expect(File('$modDirPath/index.html').readAsStringSync(), contains('WAL_V1_TRUSTED'));
        expect(restarted.getInstalled('wal-app')?.version, '1.0.0');
        expect(restarted.isModuleRunnable('wal-app'), isTrue);

        // Case D: Stale delete_candidate injected into prefs while wal-app IS installed -> must NOT delete live modDir!
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'bodock_modules_needing_recovery_v1',
          jsonEncode({
            'wal-app': {
              'moduleId': 'wal-app',
              'action': 'delete_candidate',
              'targetPath': modDirPath,
            },
          }),
        );
        final restartedStale = BodockModuleManager();
        addTearDown(restartedStale.dispose);
        await restartedStale.loadLocalState();
        expect(Directory(modDirPath).existsSync(), isTrue);
        expect(File('$modDirPath/index.html').readAsStringSync(), contains('WAL_V1_TRUSTED'));
        expect(restartedStale.isModuleNeedingRecovery('wal-app'), isFalse);

        // Case E: Malformed JSON / wrong field types / out-of-root path -> startup succeeds with zero destructive actions
        final outsideDir = await Directory.systemTemp.createTemp('bodock_outside_guard_');
        addTearDown(() async {
          if (await outsideDir.exists()) {
            await outsideDir.delete(recursive: true);
          }
        });
        await prefs.setString('bodock_modules_needing_recovery_v1', '{not valid json');
        final restartedBadJson = BodockModuleManager();
        addTearDown(restartedBadJson.dispose);
        await restartedBadJson.loadLocalState();
        expect(restartedBadJson.getInstalled('wal-app')?.version, '1.0.0');

        await prefs.setString(
          'bodock_modules_needing_recovery_v1',
          jsonEncode({
            'bad-types': {
              'moduleId': 12345,
              'action': ['not-a-string'],
              'targetPath': outsideDir.path,
            },
            'escape-attempt': {
              'moduleId': 'escape-attempt',
              'action': 'delete_candidate',
              'targetPath': outsideDir.path,
            },
          }),
        );
        final restartedBadTypes = BodockModuleManager();
        addTearDown(restartedBadTypes.dispose);
        await restartedBadTypes.loadLocalState();
        expect(outsideDir.existsSync(), isTrue);
      },
    );
  });

  group('24. Native rollback when BOTH modDir & backupDir remain + native delete_candidate startup cleanup', () {
    Uint8List buildWebBdmZip(String id, String version, String htmlBody) {
      final manifestBytes = utf8.encode(jsonEncode({
        'id': id,
        'name': 'BothDir $id',
        'version': version,
        'layer': 'secondmod',
        'format': 'web.BDM',
        'entry': 'index.html',
      }));
      final htmlBytes = utf8.encode('<html><body>$htmlBody</body></html>');
      final archive = Archive()
        ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
        ..addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test(
      'upgrade rollback where BOTH candidate modDir rename and delete fail leaves both dirs, records restore_backup recovery journal, blocks runnable, and safely restores v1 on restart without data loss',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bodock_bothdirs_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final v1Bytes = buildWebBdmZip('both-dirs-app', '1.0.0', 'BOTH_V1_ORIGINAL');
        final v2Bytes = buildWebBdmZip('both-dirs-app', '2.0.0', 'BOTH_V2_UNCOMMITTED');

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        final v1 = await manager.installThirdPartyFromBytes(
          v1Bytes,
          fileName: 'both-dirs-app-v1.web.BDM',
        );
        final modDirPath = v1.localPath!;

        // Inject prefs commit failure + BOTH candidate rename AND delete failure!
        manager.persistInstalledOverride = (_, __) async => false;
        manager.beforeDiskRollbackRemoveCandidateForTest = (_, modDir, __) async {
          throw FileSystemException('Simulated locked candidate dir', modDir.path);
        };

        await expectLater(
          manager.installThirdPartyFromBytes(v2Bytes, fileName: 'both-dirs-app-v2.web.BDM'),
          throwsA(
            isA<BodockModuleRecoveryRequiredException>()
                .having((e) => e.action, 'action', 'restore_backup'),
          ),
        );

        // Verify BOTH modDir (v2 candidate) AND backupDir (v1) exist on disk simultaneously!
        expect(Directory(modDirPath).existsSync(), isTrue);
        expect(File('$modDirPath/index.html').readAsStringSync(), contains('BOTH_V2_UNCOMMITTED'));
        final modulesRoot = Directory('${tempDir.path}/bodock_modules');
        final backups = modulesRoot
            .listSync()
            .whereType<Directory>()
            .where((d) => d.path.contains('.backup_both-dirs-app_'))
            .toList();
        expect(backups, hasLength(1));
        expect(File('${backups.first.path}/index.html').readAsStringSync(), contains('BOTH_V1_ORIGINAL'));

        // Must be marked needing recovery & non-runnable!
        expect(manager.isModuleNeedingRecovery('both-dirs-app'), isTrue);
        expect(manager.isModuleRunnable('both-dirs-app'), isFalse);

        // Restart -> loadLocalState safely discards uncommitted modDir and restores backupDir (v1)
        final restarted = BodockModuleManager();
        addTearDown(restarted.dispose);
        await restarted.loadLocalState();
        expect(restarted.isModuleNeedingRecovery('both-dirs-app'), isFalse);
        expect(restarted.isModuleRunnable('both-dirs-app'), isTrue);
        expect(restarted.getInstalled('both-dirs-app')?.version, '1.0.0');
        expect(Directory(modDirPath).existsSync(), isTrue);
        expect(File('$modDirPath/index.html').readAsStringSync(), contains('BOTH_V1_ORIGINAL'));
        expect(backups.first.existsSync(), isFalse);

        // Retry upgrade to v2 succeeds cleanly
        final v2 = await restarted.installThirdPartyFromBytes(
          v2Bytes,
          fileName: 'both-dirs-app-v2.web.BDM',
        );
        expect(v2.version, '2.0.0');
        expect(File('$modDirPath/index.html').readAsStringSync(), contains('BOTH_V2_UNCOMMITTED'));
      },
    );

    test(
      'first-install native rollback delete failure records delete_candidate and loadLocalState cleans orphan modDir on restart',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bodock_nat_delcand_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final v1Bytes = buildWebBdmZip('first-orphan-app', '1.0.0', 'ORPHAN_V1');
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        manager.persistInstalledOverride = (_, __) async => false;
        manager.beforeDiskRollbackRemoveCandidateForTest = (_, modDir, __) async {
          throw FileSystemException('Locked orphan dir', modDir.path);
        };

        await expectLater(
          manager.installThirdPartyFromBytes(v1Bytes, fileName: 'first-orphan-app.web.BDM'),
          throwsA(
            isA<BodockModuleRecoveryRequiredException>()
                .having((e) => e.action, 'action', 'delete_candidate'),
          ),
        );
        final orphanDir = Directory('${tempDir.path}/bodock_modules/first-orphan-app');
        expect(orphanDir.existsSync(), isTrue);
        expect(manager.isModuleNeedingRecovery('first-orphan-app'), isTrue);

        // Restart -> native delete_candidate cleans up orphanDir and clears journal
        final restarted = BodockModuleManager();
        addTearDown(restarted.dispose);
        await restarted.loadLocalState();
        expect(orphanDir.existsSync(), isFalse);
        expect(restarted.isModuleNeedingRecovery('first-orphan-app'), isFalse);
        expect(restarted.getInstalled('first-orphan-app'), isNull);
      },
    );
  });

  group('25. Remote public installModuleWithResult BDM web rollback & A/B rollback failure propagation', () {
    Uint8List buildWebBdmZip(String id, String version, String htmlBody) {
      final manifestBytes = utf8.encode(jsonEncode({
        'id': id,
        'name': 'Remote $id',
        'version': version,
        'layer': 'secondmod',
        'format': 'web.BDM',
        'entry': 'index.html',
      }));
      final htmlBytes = utf8.encode('<html><body>$htmlBody</body></html>');
      final archive = Archive()
        ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
        ..addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test(
      'remote installModuleWithResult web BDM restores prior web package on prefs failure and skippedInUse, and throws BodockModuleRecoveryRequiredException on web or A/B rollback failure',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bodock_remote_web_bdm_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final abStore = BodockAbSlotStore(Directory('${tempDir.path}/ab_slots'));
        final bridge = BodockRootBridge();
        await abStore.init();
        await bridge.init();
        final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

        final v1Bytes = buildWebBdmZip('remote-web-bdm', '1.0.0', 'REMOTE_V1_BODY');
        final v2Bytes = buildWebBdmZip('remote-web-bdm', '2.0.0', 'REMOTE_V2_BODY');
        final v1Sha = BodockModuleCrypto.sha256Hex(v1Bytes);
        final v2Sha = BodockModuleCrypto.sha256Hex(v2Bytes);

        final client = MockClient((req) async {
          if (req.url.toString().contains('v1.web.BDM')) {
            return http.Response.bytes(v1Bytes, 200);
          }
          if (req.url.toString().contains('v2.web.BDM')) {
            return http.Response.bytes(v2Bytes, 200);
          }
          return http.Response('not found', 404);
        });

        final webStore = <String, String>{};
        final manager = BodockModuleManager()
          ..forceWebInstallPathForTest = true
          ..configureModuleHttpClientForTest(client)
          ..attachEvcRuntime(runtime);
        addTearDown(manager.dispose);
        manager.webLoadModulePackageOverride = (id) async => webStore[id];
        manager.webSaveModulePackageOverride = (id, payload) async {
          webStore[id] = payload;
          return true;
        };
        manager.webDeleteModulePackageOverride = (id) async {
          webStore.remove(id);
          return true;
        };

        final v1Manifest = BodockModuleManifest(
          id: 'remote-web-bdm',
          name: 'Remote Web BDM',
          version: '1.0.0',
          layer: BodockLayer.secondmod,
          format: 'web.BDM',
          entry: 'index.html',
          downloadUrl: 'https://bdo.753210.xyz/mod/remote-web-bdm-v1.web.BDM',
          sha256: v1Sha,
        );
        final v2Manifest = BodockModuleManifest(
          id: 'remote-web-bdm',
          name: 'Remote Web BDM',
          version: '2.0.0',
          layer: BodockLayer.secondmod,
          format: 'web.BDM',
          entry: 'index.html',
          downloadUrl: 'https://bdo.753210.xyz/mod/remote-web-bdm-v2.web.BDM',
          sha256: v2Sha,
        );

        // Install v1 cleanly
        final r1 = await manager.installModuleWithResult(v1Manifest);
        expect(r1.wasInstalled, isTrue);
        final v1SavedPayload = webStore['remote-web-bdm']!;
        expect(v1SavedPayload, contains('REMOTE_V1_BODY'));
        expect(abStore.getRecord('remote-web-bdm')?.activeVersion, '1.0.0');

        // Case A: v2 skippedInUse -> must restore v1 web payload (not leave v2 in webStore!)
        abStore.markInUse('remote-web-bdm');
        final rSkip = await manager.installModuleWithResult(v2Manifest, skipIfInUse: true);
        expect(rSkip.status, BodockModuleInstallStatus.skippedInUse);
        expect(webStore['remote-web-bdm'], v1SavedPayload);
        expect(manager.getInstalled('remote-web-bdm')?.version, '1.0.0');
        abStore.markIdle('remote-web-bdm');

        // Case B: v2 prefs commit fails -> restores exact v1 web payload & A/B slot
        manager.persistInstalledOverride = (_, __) async => false;
        await expectLater(
          manager.installModuleWithResult(v2Manifest),
          throwsA(isA<StateError>()),
        );
        expect(webStore['remote-web-bdm'], v1SavedPayload);
        expect(abStore.getRecord('remote-web-bdm')?.activeVersion, '1.0.0');
        expect(manager.getInstalled('remote-web-bdm')?.version, '1.0.0');
        expect(manager.isModuleNeedingRecovery('remote-web-bdm'), isFalse);

        // Case C: v2 prefs commit fails AND A/B rollback throws -> MUST NOT be log-only!
        manager.abRollbackOverrideForTest = (_, __) async {
          throw StateError('Simulated A/B rollback corruption');
        };
        await expectLater(
          manager.installModuleWithResult(v2Manifest),
          throwsA(
            isA<BodockModuleRecoveryRequiredException>()
                .having((e) => e.action, 'action', 'rollback_ab_slot'),
          ),
        );
        expect(manager.isModuleNeedingRecovery('remote-web-bdm'), isTrue);
        expect(manager.isModuleRunnable('remote-web-bdm'), isFalse);

        // Case D: v2 prefs commit fails AND web rollback re-save returns false -> restore_web_package recovery required
        manager.abRollbackOverrideForTest = null;
        var saveStep = 0;
        manager.webSaveModulePackageOverride = (id, payload) async {
          saveStep++;
          if (saveStep == 2) return false;
          webStore[id] = payload;
          return true;
        };
        await expectLater(
          manager.installModuleWithResult(v2Manifest),
          throwsA(
            isA<BodockModuleRecoveryRequiredException>()
                .having((e) => e.action, 'action', 'restore_web_package'),
          ),
        );
        expect(manager.isModuleNeedingRecovery('remote-web-bdm'), isTrue);
        expect(manager.isModuleRunnable('remote-web-bdm'), isFalse);
      },
    );
  });

  group('26. BodockWebPackageStoreEngine bidirectional stale fallback & public uninstallModule failure handling', () {
    test(
      'BodockWebPackageStoreEngine handles both stale-IDB and stale-localStorage directions fail-closed (VM engine unit test, not Chromium)',
      () async {
        final idb = <String, String>{};
        final ls = <String, String>{};
        var failIdbPut = false;
        var failIdbDelete = false;
        var failLsSet = false;
        var failLsRemove = false;

        BodockWebPackageStoreEngine makeEngine() {
          return BodockWebPackageStoreEngine(
            idbPut: (id, payload) async {
              if (failIdbPut) return false;
              idb[id] = payload;
              return true;
            },
            idbGet: (id) async => idb[id],
            idbDelete: (id) async {
              if (failIdbDelete) return false;
              idb.remove(id);
              return true;
            },
            lsGet: (k) => ls[k],
            lsSet: (k, v) {
              if (failLsSet) throw StateError('QuotaExceededError');
              ls[k] = v;
            },
            lsRemove: (k) {
              if (failLsRemove) throw StateError('SecurityError');
              ls.remove(k);
            },
            lsKeys: () => ls.keys,
          );
        }

        // Direction 1: IDB has old v1; v2 IDB put fails -> localStorage fallback succeeds -> stale IDB delete fails!
        // Reload (fresh engine with empty memCache) MUST read newer v2 from localStorage, NOT stale v1 from IDB.
        idb['eng-mod'] = '{"version":"1.0.0","body":"STALE_IDB_V1"}';
        failIdbPut = true;
        failIdbDelete = true;
        final eng1 = makeEngine();
        expect(await eng1.save('eng-mod', '{"version":"2.0.0","body":"NEWER_LS_V2"}'), isTrue);
        final reloaded1 = makeEngine();
        expect(await reloaded1.load('eng-mod'), contains('NEWER_LS_V2'));

        // Direction 2: localStorage has old v2; v3 IDB put succeeds, BOTH localStorage marker write AND remove FAIL!
        // Save MUST fail closed (false) and NOT populate memCache so callers never treat shadowed IDB as success.
        failIdbPut = false;
        failIdbDelete = false;
        failLsSet = true;
        failLsRemove = true;
        final eng2 = makeEngine();
        expect(await eng2.save('eng-mod', '{"version":"3.0.0","body":"SHADOWED_IDB_V3"}'), isFalse);
        expect(eng2.memCache.containsKey('eng-mod'), isFalse);
        // Reload remains consistent with v2 in localStorage (no split-brain IDB v3 left behind)
        final reloaded2 = makeEngine();
        expect(await reloaded2.load('eng-mod'), contains('NEWER_LS_V2'));

        // Direction 3: localStorage marker write fails, BUT localStorage.remove succeeds -> IDB v3 is authoritative!
        failLsSet = true;
        failLsRemove = false;
        final eng3 = makeEngine();
        expect(await eng3.save('eng-mod', '{"version":"3.0.0","body":"AUTHORITATIVE_IDB_V3"}'), isTrue);
        final reloaded3 = makeEngine();
        expect(await reloaded3.load('eng-mod'), contains('AUTHORITATIVE_IDB_V3'));
      },
    );

    test(
      'public uninstallModule fails closed on prefs persistence failure without deleting disk files, and records recovery journal on web delete failure',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('bodock_uninst_fail_');
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );

        final manifestBytes = utf8.encode(jsonEncode({
          'id': 'uninst-fail-app',
          'name': 'Uninstall Fail App',
          'version': '1.0.0',
          'layer': 'secondmod',
          'format': 'web.BDM',
          'entry': 'index.html',
        }));
        final htmlBytes = utf8.encode('<html><body>UNINST_FAIL</body></html>');
        final archive = Archive()
          ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
          ..addFile(ArchiveFile('index.html', htmlBytes.length, htmlBytes));
        final bytes = Uint8List.fromList(ZipEncoder().encode(archive));

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        final installed = await manager.installThirdPartyFromBytes(
          bytes,
          fileName: 'uninst-fail-app.web.BDM',
        );
        final modDir = Directory(installed.localPath!);

        // Case A: tombstone persist fails -> uninstallModule throws & preserves installed state + disk files
        manager.persistUninstalledOverride = (_, __) async => false;
        await expectLater(
          manager.uninstallModule('uninst-fail-app'),
          throwsA(isA<StateError>()),
        );
        expect(manager.getInstalled('uninst-fail-app')?.version, '1.0.0');
        expect(modDir.existsSync(), isTrue);

        // Case B: installed persist fails -> uninstallModule throws & preserves installed state + disk files
        manager.persistUninstalledOverride = null;
        manager.persistInstalledOverride = (_, __) async => false;
        await expectLater(
          manager.uninstallModule('uninst-fail-app'),
          throwsA(isA<StateError>()),
        );
        expect(manager.getInstalled('uninst-fail-app')?.version, '1.0.0');
        expect(modDir.existsSync(), isTrue);

        // Case C: Web uninstall where prefs commit succeeds but webDeleteModulePackage returns false -> recovery required!
        manager.persistInstalledOverride = null;
        manager.forceWebInstallPathForTest = true;
        final webStore = <String, String>{'uninst-fail-app': '{"v":"1.0.0"}'};
        manager.webDeleteModulePackageOverride = (_) async => false;
        await expectLater(
          manager.uninstallModule('uninst-fail-app'),
          throwsA(
            isA<BodockModuleRecoveryRequiredException>()
                .having((e) => e.action, 'action', 'delete_candidate'),
          ),
        );
        expect(manager.isModuleNeedingRecovery('uninst-fail-app'), isTrue);

        // Restart once web delete works -> startup cleans orphan web package & clears journal
        final restarted = BodockModuleManager()..forceWebInstallPathForTest = true;
        addTearDown(restarted.dispose);
        restarted.webDeleteModulePackageOverride = (id) async {
          webStore.remove(id);
          return true;
        };
        await restarted.loadLocalState();
        expect(webStore.containsKey('uninst-fail-app'), isFalse);
        expect(restarted.isModuleNeedingRecovery('uninst-fail-app'), isFalse);
      },
    );
  });

}
