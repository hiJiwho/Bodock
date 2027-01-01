import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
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
}
