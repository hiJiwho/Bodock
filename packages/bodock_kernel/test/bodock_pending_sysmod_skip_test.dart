import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingSysmodHttpClient extends http.BaseClient {
  _RecordingSysmodHttpClient(this.responsesByUrl);

  final Map<String, Uint8List> responsesByUrl;
  final List<String> requestedUrls = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final url = request.url.toString();
    requestedUrls.add(url);
    final payload = responsesByUrl[url];
    if (payload == null) {
      return http.StreamedResponse(
        Stream<List<int>>.value(const <int>[]),
        404,
        headers: {'content-type': 'text/plain'},
        request: request,
      );
    }
    return http.StreamedResponse(
      Stream<List<int>>.value(payload),
      200,
      headers: {'content-type': 'application/octet-stream'},
      request: request,
    );
  }
}

class _StubSysmodRegistryManager extends BodockModuleManager {
  _StubSysmodRegistryManager(this._registryFixture);

  final BodockRegistry _registryFixture;

  @override
  Future<BodockRegistry> fetchSysmodRegistry({bool force = false}) async {
    return _registryFixture;
  }

  @override
  Future<BodockRegistry> fetchRegistry({bool force = false}) async {
    return BodockRegistry.fromJson(const {
      'schemaVersion': 3,
      'modules': <Map<String, dynamic>>[],
    });
  }
}

void main() {
  group('BodockModuleManager.installRequiredSystemModules pending guard', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmpDir = await Directory.systemTemp.createTemp('bodock_pending_sysmod_');
      abStore = BodockAbSlotStore(tmpDir);
      await abStore.init();
      evcRuntime = BodockEvcRuntime(
        abStore: abStore,
        bridge: BodockRootBridge(),
      );
    });

    tearDown(() async {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test(
      'skips pending:true sysmod (oobe) without attempting download while installing ready sysmods',
      () async {
        const readyUrl =
            'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/system/icon-pack.sys.BDM';
        const pendingOobeUrl =
            'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/system/oobe.sys.BDM';

        final iconBytes = BodockModuleCrypto.encrypt(
          plaintext: Uint8List.fromList([10, 20, 30, 40]),
          moduleId: 'icon-pack',
        );
        final iconSha = BodockModuleCrypto.sha256Hex(iconBytes);

        final sysReg = BodockRegistry.fromJson({
          'schemaVersion': 3,
          'modules': [
            {
              'id': 'icon-pack',
              'name': 'Icon Pack',
              'version': '0.9.0',
              'layer': 'sysmod',
              'format': 'sys.BDM',
              'url': readyUrl,
              'sha256': iconSha,
              'entry': 'main.evc',
            },
            {
              'id': 'oobe',
              'name': 'OOBE',
              'version': '0.9.0',
              'layer': 'sysmod',
              'format': 'sys.BDM',
              'url': pendingOobeUrl,
              'sha256': '',
              'entry': 'main.evc',
              'pending': true,
            },
          ],
        });

        final httpClient = _RecordingSysmodHttpClient({
          readyUrl: iconBytes,
        });
        final manager = _StubSysmodRegistryManager(sysReg)
          ..attachEvcRuntime(evcRuntime)
          ..configureModuleHttpClientForTest(httpClient);

        await manager.installRequiredSystemModules();

        expect(httpClient.requestedUrls, [readyUrl]);
        expect(httpClient.requestedUrls, isNot(contains(pendingOobeUrl)));
        expect(manager.installedModules.any((m) => m.id == 'icon-pack'), isTrue);
        expect(manager.installedModules.any((m) => m.id == 'oobe'), isFalse);
        expect(manager.availableUpdates.any((m) => m.id == 'oobe'), isFalse);
      },
    );

    test(
      'silentSyncAndForceUpdateAll skips pending oobe sysmod (0 requests) while requesting ready sysmod',
      () async {
        const readyUrl =
            'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/system/icon-pack.sys.BDM';
        const pendingOobeUrl =
            'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/system/oobe.sys.BDM';

        final iconBytes = BodockModuleCrypto.encrypt(
          plaintext: Uint8List.fromList([10, 20, 30, 40]),
          moduleId: 'icon-pack',
        );
        final iconSha = BodockModuleCrypto.sha256Hex(iconBytes);

        final sysReg = BodockRegistry.fromJson({
          'schemaVersion': 3,
          'modules': [
            {
              'id': 'icon-pack',
              'name': 'Icon Pack',
              'version': '0.9.0',
              'layer': 'sysmod',
              'format': 'sys.BDM',
              'url': readyUrl,
              'sha256': iconSha,
              'entry': 'main.evc',
            },
            {
              'id': 'oobe',
              'name': 'OOBE',
              'version': '0.9.0',
              'layer': 'sysmod',
              'format': 'sys.BDM',
              'url': pendingOobeUrl,
              'sha256': '',
              'entry': 'main.evc',
              'pending': true,
            },
          ],
        });

        final httpClient = _RecordingSysmodHttpClient({
          readyUrl: iconBytes,
        });
        final manager = _StubSysmodRegistryManager(sysReg)
          ..attachEvcRuntime(evcRuntime)
          ..configureModuleHttpClientForTest(httpClient);

        await manager.silentSyncAndForceUpdateAll();

        expect(httpClient.requestedUrls, contains(readyUrl));
        expect(
          httpClient.requestedUrls.where((u) => u == pendingOobeUrl),
          isEmpty,
        );
        expect(manager.installedModules.any((m) => m.id == 'icon-pack'), isTrue);
        expect(manager.installedModules.any((m) => m.id == 'oobe'), isFalse);
        expect(manager.allCatalogModules.any((m) => m.id == 'oobe'), isFalse);
      },
    );

    test(
      'skips required:false sysmod and native oobe even when pending flag is omitted',
      () async {
        const readyUrl =
            'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/system/icon-pack.sys.BDM';
        const oobeUrl =
            'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/system/oobe.sys.BDM';
        const optionalUrl =
            'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/system/optional-tool.sys.BDM';

        final iconBytes = BodockModuleCrypto.encrypt(
          plaintext: Uint8List.fromList([1, 2, 3, 4]),
          moduleId: 'icon-pack',
        );
        final iconSha = BodockModuleCrypto.sha256Hex(iconBytes);

        final sysReg = BodockRegistry.fromJson({
          'schemaVersion': 3,
          'modules': [
            {
              'id': 'icon-pack',
              'name': 'Icon Pack',
              'version': '0.9.0',
              'layer': 'sysmod',
              'format': 'sys.BDM',
              'url': readyUrl,
              'sha256': iconSha,
              'entry': 'main.evc',
            },
            {
              'id': 'oobe',
              'name': 'OOBE',
              'version': '0.9.0',
              'layer': 'sysmod',
              'format': 'sys.BDM',
              'url': oobeUrl,
              'sha256': '',
              'entry': 'main.evc',
              'required': false,
            },
            {
              'id': 'optional-tool',
              'name': 'Optional Tool',
              'version': '0.9.0',
              'layer': 'sysmod',
              'format': 'sys.BDM',
              'url': optionalUrl,
              'sha256': '',
              'entry': 'main.evc',
              'required': false,
            },
          ],
        });

        final httpClient = _RecordingSysmodHttpClient({readyUrl: iconBytes});
        final manager = _StubSysmodRegistryManager(sysReg)
          ..attachEvcRuntime(evcRuntime)
          ..configureModuleHttpClientForTest(httpClient);

        await manager.installRequiredSystemModules();

        expect(httpClient.requestedUrls, [readyUrl]);
        expect(httpClient.requestedUrls, isNot(contains(oobeUrl)));
        expect(httpClient.requestedUrls, isNot(contains(optionalUrl)));
      },
    );
  });
}
