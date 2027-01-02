@TestOn('browser')
library;

import 'dart:convert';
import 'package:bodock_kernel/src/runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) 'package:bodock_kernel/src/runtime/bodock_web_platform_web.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real-browser IndexedDB + localStorage integration test for web module storage.
///
/// NOTE: Must be executed on a real Chromium host (`flutter test --platform=chrome
/// test/bodock_web_storage_browser_test.dart`). Skipped automatically on VM runs.
void main() {
  test(
    'real browser IndexedDB save, load, and delete round-trip',
    () async {
      const moduleId = 'browser-idb-roundtrip-mod';
      final payloadV1 = jsonEncode({
        'id': moduleId,
        'version': '1.0.0',
        'body': 'BROWSER_IDB_V1',
      });
      final payloadV2 = jsonEncode({
        'id': moduleId,
        'version': '2.0.0',
        'body': 'BROWSER_IDB_V2',
      });

      expect(await bodockWebSaveModulePackage(moduleId, payloadV1), isTrue);
      expect(await bodockWebLoadModulePackage(moduleId), payloadV1);

      expect(await bodockWebSaveModulePackage(moduleId, payloadV2), isTrue);
      expect(await bodockWebLoadModulePackage(moduleId), payloadV2);

      expect(await bodockWebDeleteModulePackage(moduleId), isTrue);
      expect(await bodockWebLoadModulePackage(moduleId), isNull);
    },
  );
}
