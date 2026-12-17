import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _MockBdmHttpClient extends http.BaseClient {
  _MockBdmHttpClient({
    required this.bytes,
    this.contentType = 'application/octet-stream',
  });

  final Uint8List bytes;
  final String contentType;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      headers: {'content-type': contentType},
      request: request,
    );
  }
}

void main() {
  group('BodockModuleManager .BDM install defense', () {
    late Directory tmpDir;
    late BodockAbSlotStore abStore;
    late BodockEvcRuntime evcRuntime;
    late BodockModuleManager manager;
    late Uint8List v1Bytes;
    late String v1Sha;
    late Uint8List v2Bytes;
    late String v2Sha;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmpDir = await Directory.systemTemp.createTemp('bodock_bdm_defense_');
      abStore = BodockAbSlotStore(tmpDir);
      await abStore.init();
      evcRuntime = BodockEvcRuntime(
        abStore: abStore,
        bridge: BodockRootBridge(),
      );
      manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);

      v1Bytes = BodockModuleCrypto.encrypt(
        plaintext: Uint8List.fromList([1, 2, 3, 4]),
        moduleId: 'clock',
      );
      v1Sha = BodockModuleCrypto.sha256Hex(v1Bytes);

      v2Bytes = BodockModuleCrypto.encrypt(
        plaintext: Uint8List.fromList([5, 6, 7, 8]),
        moduleId: 'clock',
      );
      v2Sha = BodockModuleCrypto.sha256Hex(v2Bytes);

      // Pre-install valid v1 .BDM module into slot A.
      manager.configureModuleHttpClientForTest(
        _MockBdmHttpClient(bytes: v1Bytes),
      );
      await manager.installModule(
        BodockModuleManifest(
          id: 'clock',
          name: '시계',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          format: 'flutter.BDM',
          url: 'https://example.com/first/clock.flutter.BDM',
          sha256: v1Sha,
          entry: 'logic.js',
        ),
      );
      expect(abStore.getRecord('clock')?.activeVersion, '1.0.0');
    });

    tearDown(() async {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test('rejects text/html response and preserves existing v1 slot', () async {
      manager.configureModuleHttpClientForTest(
        _MockBdmHttpClient(
          bytes: Uint8List.fromList('<!doctype html><html>404</html>'.codeUnits),
          contentType: 'text/html; charset=utf-8',
        ),
      );

      await expectLater(
        () => manager.installModule(
          BodockModuleManifest(
            id: 'clock',
            name: '시계',
            version: '2.0.0',
            layer: BodockLayer.firstmod,
            format: 'flutter.BDM',
            url: 'https://example.com/first/clock.flutter.BDM',
            sha256: v2Sha,
            entry: 'logic.js',
          ),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('HTML'),
          ),
        ),
      );

      final rec = abStore.getRecord('clock');
      expect(rec?.activeVersion, '1.0.0');
      expect(rec?.activeSha256, v1Sha);
      expect(rec?.activeSlot, 'a');
    });

    test('rejects non-BDEC payload and preserves existing v1 slot', () async {
      manager.configureModuleHttpClientForTest(
        _MockBdmHttpClient(
          bytes: Uint8List.fromList('NOT_A_BDM_PAYLOAD_123456'.codeUnits),
          contentType: 'application/octet-stream',
        ),
      );

      await expectLater(
        () => manager.installModule(
          const BodockModuleManifest(
            id: 'clock',
            name: '시계',
            version: '2.0.0',
            layer: BodockLayer.firstmod,
            format: 'flutter.BDM',
            url: 'https://example.com/first/clock.flutter.BDM',
            entry: 'logic.js',
          ),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('BDEC'),
          ),
        ),
      );

      final rec = abStore.getRecord('clock');
      expect(rec?.activeVersion, '1.0.0');
      expect(rec?.activeSha256, v1Sha);
      expect(rec?.activeSlot, 'a');
    });

    test('rejects SHA-256 mismatch and preserves existing v1 slot', () async {
      manager.configureModuleHttpClientForTest(
        _MockBdmHttpClient(
          bytes: v2Bytes,
          contentType: 'application/octet-stream',
        ),
      );

      await expectLater(
        () => manager.installModule(
          const BodockModuleManifest(
            id: 'clock',
            name: '시계',
            version: '2.0.0',
            layer: BodockLayer.firstmod,
            format: 'flutter.BDM',
            url: 'https://example.com/first/clock.flutter.BDM',
            sha256: '0000000000000000000000000000000000000000000000000000000000000000',
            entry: 'logic.js',
          ),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('SHA-256'),
          ),
        ),
      );

      final rec = abStore.getRecord('clock');
      expect(rec?.activeVersion, '1.0.0');
      expect(rec?.activeSha256, v1Sha);
      expect(rec?.activeSlot, 'a');
    });
  });
}
