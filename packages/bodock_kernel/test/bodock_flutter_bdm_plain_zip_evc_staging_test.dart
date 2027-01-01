import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _MockBytesHttpClient extends http.BaseClient {
  _MockBytesHttpClient(this.bytes);

  final Uint8List bytes;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      headers: {'content-type': 'application/octet-stream'},
      request: request,
    );
  }
}

Uint8List _zipEntries(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Task 2: .flutter.BDM plain ZIP / BDEC / EVC A/B staging', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;
    late BodockModuleManager manager;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmpDir = await Directory.systemTemp.createTemp('bodock_flutter_bdm_test_');
      const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (call) async {
        return tmpDir.path;
      });
      abStore = BodockAbSlotStore(tmpDir);
      await abStore.init();
      evcRuntime = BodockEvcRuntime(
        abStore: abStore,
        bridge: BodockRootBridge(),
      );
      manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
    });

    tearDown(() async {
      try {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    test('Store install accepts tier=second plain ZIP .flutter.BDM and stages module.evc into A/B slot', () async {
      final fakeEvc = Uint8List.fromList(utf8.encode('EVC_BYTECODE_PAYLOAD_V1'));
      final zipBytes = _zipEntries({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'community-calc',
          'name': 'Community Calc',
          'version': '1.0.0',
          'tier': 'second',
          'format': 'flutter.BDM',
        })),
        'module.evc': fakeEvc,
      });
      final zipSha = BodockModuleCrypto.sha256Hex(zipBytes);

      manager.configureModuleHttpClientForTest(_MockBytesHttpClient(zipBytes));

      final manifest = BodockModuleManifest(
        id: 'community-calc',
        name: 'Community Calc',
        version: '1.0.0',
        layer: BodockLayer.secondmod,
        tier: BodockTier.second,
        format: 'flutter.BDM',
        entry: 'module.evc',
        url: 'https://example.invalid/second/community-calc.flutter.BDM',
        sha256: zipSha,
      );

      final installed = await manager.installModule(manifest);
      expect(installed.id, 'community-calc');
      expect(manager.getInstalled('community-calc') != null, isTrue);

      final loadedEvc = await abStore.readActiveBytecode(
        'community-calc',
        masterKey: evcRuntime.masterKey,
      );
      expect(loadedEvc, isNotNull);
      expect(loadedEvc, equals(fakeEvc));
    });

    test('Store install preserves existing BDEC-wrapped first/*.flutter.BDM and system/*.sys.BDM', () async {
      final rawEvc = Uint8List.fromList(utf8.encode('FIRST_PARTY_EVC_V2'));
      final bdecBytes = BodockModuleCrypto.encrypt(
        plaintext: rawEvc,
        moduleId: 'clock',
        masterKey: evcRuntime.masterKey,
      );
      expect(bdecBytes.sublist(0, 4), equals([0x42, 0x44, 0x45, 0x43]));

      manager.configureModuleHttpClientForTest(_MockBytesHttpClient(bdecBytes));

      final manifest = BodockModuleManifest(
        id: 'clock',
        name: 'Clock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        tier: BodockTier.first,
        format: 'flutter.BDM',
        entry: 'module.evc',
        url: 'https://example.invalid/first/clock.flutter.BDM',
        sha256: BodockModuleCrypto.sha256Hex(bdecBytes),
      );

      await manager.installModule(manifest);
      final loaded = await abStore.readActiveBytecode(
        'clock',
        masterKey: evcRuntime.masterKey,
      );
      expect(loaded, equals(rawEvc));
    });

    test('Store install rejects plain ZIP for tier=first with BDEC magic mismatch', () async {
      final zipBytes = _zipEntries({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'spoof-first',
          'name': 'Spoof First',
          'version': '1.0.0',
          'tier': 'first',
          'format': 'flutter.BDM',
        })),
        'module.evc': utf8.encode('EVC'),
      });
      manager.configureModuleHttpClientForTest(_MockBytesHttpClient(zipBytes));

      final manifest = BodockModuleManifest(
        id: 'spoof-first',
        name: 'Spoof First',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        tier: BodockTier.first,
        format: 'flutter.BDM',
        entry: 'module.evc',
        url: 'https://example.invalid/first/spoof-first.flutter.BDM',
      );

      await expectLater(
        manager.installModule(manifest),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('BDEC 매직 헤더 불일치'))),
      );
    });

    test('Store install rejects corrupt plain JSON and missing module.evc with clear FormatException', () async {
      // 1) Plain JSON payload
      final jsonBytes = Uint8List.fromList(utf8.encode('{"id":"broken"}'));
      manager.configureModuleHttpClientForTest(_MockBytesHttpClient(jsonBytes));
      final jsonManifest = BodockModuleManifest(
        id: 'broken-json',
        name: 'Broken',
        version: '1.0.0',
        layer: BodockLayer.secondmod,
        tier: BodockTier.second,
        format: 'flutter.BDM',
        entry: 'module.evc',
        url: 'https://example.invalid/second/broken-json.flutter.BDM',
      );
      await expectLater(
        manager.installModule(jsonManifest),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('평문 JSON'))),
      );

      // 2) Plain ZIP missing module.evc
      final missingEvcZip = _zipEntries({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'no-evc',
          'name': 'No EVC',
          'version': '1.0.0',
          'tier': 'second',
          'format': 'flutter.BDM',
        })),
      });
      manager.configureModuleHttpClientForTest(_MockBytesHttpClient(missingEvcZip));
      final noEvcManifest = BodockModuleManifest(
        id: 'no-evc',
        name: 'No EVC',
        version: '1.0.0',
        layer: BodockLayer.secondmod,
        tier: BodockTier.second,
        format: 'flutter.BDM',
        entry: 'module.evc',
        url: 'https://example.invalid/second/no-evc.flutter.BDM',
      );
      await expectLater(
        manager.installModule(noEvcManifest),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('E_BDM_MISSING_EVC'))),
      );
    });

    test('Local sideload stages module.evc into A/B slot and enforces tier=second', () async {
      final evcBytes = Uint8List.fromList(utf8.encode('SIDELOAD_EVC_BYTECODE'));
      final sideloadZip = _zipEntries({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'sideload-flutter-mod',
          'name': 'Sideload Flutter Mod',
          'version': '1.2.3',
          // Attempted tier spoofing must be clamped to second.
          'tier': 'system',
          'format': 'flutter.BDM',
        })),
        'module.evc': evcBytes,
      });

      final installed = await manager.installThirdPartyFromBytes(
        sideloadZip,
        fileName: 'sideload-flutter-mod.flutter.BDM',
      );
      expect(installed.id, 'sideload-flutter-mod');
      expect(installed.resolvedTier, BodockTier.second);

      final loaded = await abStore.readActiveBytecode(
        'sideload-flutter-mod',
        masterKey: evcRuntime.masterKey,
      );
      expect(loaded, equals(evcBytes));
    });

    test('Local sideload rejects missing/empty module.evc and plain JSON cleanly', () async {
      final emptyEvcZip = _zipEntries({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'empty-evc-mod',
          'name': 'Empty EVC',
          'version': '1.0.0',
          'tier': 'second',
          'format': 'flutter.BDM',
        })),
        'module.evc': <int>[],
      });

      await expectLater(
        manager.installThirdPartyFromBytes(
          emptyEvcZip,
          fileName: 'empty-evc-mod.flutter.BDM',
        ),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('E_BDM_MISSING_EVC'))),
      );

      final missingEvcZip = _zipEntries({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'missing-evc-mod',
          'name': 'Missing EVC',
          'version': '1.0.0',
          'tier': 'second',
          'format': 'flutter.BDM',
        })),
      });

      await expectLater(
        manager.installThirdPartyFromBytes(
          missingEvcZip,
          fileName: 'missing-evc-mod.flutter.BDM',
        ),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('E_BDM_MISSING_EVC'))),
      );

      final plainJson = Uint8List.fromList(utf8.encode('{"id":"bad"}'));
      await expectLater(
        manager.installThirdPartyFromBytes(
          plainJson,
          fileName: 'bad.flutter.BDM',
        ),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('평문 JSON'))),
      );
    });
  });
}
