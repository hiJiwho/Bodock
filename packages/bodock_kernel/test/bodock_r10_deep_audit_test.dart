import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/hosting/bodock/index.html').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  group('BDK-R10-01: hosting/boteach hardening (removed in R35)', () {
    final boteachFile = File('${repoRoot.path}/hosting/boteach/index.html');
    if (!boteachFile.existsSync()) return;
    final html = boteachFile.readAsStringSync();

    test('sanitizes hex colors, validates registry payload, and uses timeout', () {
      expect(html, contains('function sanitizeHexColor('));
      expect(html, contains('new AbortController()'));
      expect(html, contains("throw new Error('Invalid registry payload')"));
      expect(html, contains("sanitizeHexColor(rm.accentColor || base.color, '#6366F1')"));
    });

    test('uses CSPRNG for OTP and handles rejected clipboard promises', () {
      expect(html, contains('window.crypto.getRandomValues'));
      expect(html, contains('.catch(() => addLog('));
    });

    test('preserves IME/focus during catalog search and escapes pane values', () {
      expect(html, contains('id="catalogGrid"'));
      expect(html, contains('function renderCatalogGridHtml('));
      expect(html, contains(r'${escapeHtml(f.name)}'));
      expect(html, contains(r'${escapeHtml(s.local)}'));
      expect(html, contains(r'${escapeHtml(d)}'));
      expect(html, isNot(contains('oninput="catalogQuery=this.value;renderStage()"')));
    });
  });

  group('BDK-R10-02: hosting/bodock-admin hardening', () {
    final html =
        File('${repoRoot.path}/hosting/bodock-admin/index.html').readAsStringSync();

    test('uses fetchWithTimeout and surfaces NEIS RESULT error message', () {
      expect(html, contains('async function fetchWithTimeout('));
      expect(html, contains('fetchWithTimeout(buildUrl(token), opts)'));
      expect(html, contains('fetchWithTimeout(checkUrl.toString())'));
      expect(html, contains('data?.RESULT?.MESSAGE'));
    });
  });

  group('BDK-R10-03: BDEC decrypt failure wraps into BodockBdmPackageException', () {
    test('tampered BDEC envelope throws E_BDM_INVALID_ZIP instead of FormatException', () {
      final encrypted = BodockModuleCrypto.encrypt(
        plaintext: Uint8List.fromList([1, 2, 3, 4]),
        moduleId: 'sample-mod',
      );
      final tampered = Uint8List.fromList(encrypted);
      tampered[tampered.length - 1] ^= 0xFF;

      expect(
        () => BodockBdmPackageReader.readZipBytes(
          tampered,
          moduleIdHint: 'sample-mod',
        ),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.invalidZip,
          ),
        ),
      );
    });

    test('truncated BDEC header throws E_BDM_INVALID_ZIP instead of FormatException', () {
      final truncated = Uint8List.fromList([0x42, 0x44, 0x45, 0x43, 0x01, 0x00]);
      expect(
        () => BodockBdmPackageReader.readZipBytes(
          truncated,
          moduleIdHint: 'sample-mod',
        ),
        throwsA(
          isA<BodockBdmPackageException>().having(
            (e) => e.code,
            'code',
            BodockBdmPackageErrorCodes.invalidZip,
          ),
        ),
      );
    });
  });

  group('BDK-R10-04: BodockAbSlotStore stale cache guard', () {
    test('readActiveBytecode verifies record identity before caching', () async {
      final tempDir = await Directory.systemTemp.createTemp('bodock_r10_ab_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final store = BodockAbSlotStore(tempDir);
      await store.init();
      final bytes = Uint8List.fromList([10, 20, 30, 40]);
      final ok = await store.silentAbUpdate(
        moduleId: 'test-mod',
        tier: 'first',
        version: '1.0.0',
        encryptedBytes: bytes,
      );
      expect(ok, isTrue);

      final loaded = await store.readActiveBytecode('test-mod');
      expect(loaded, equals(bytes));

      await store.removeModule('test-mod');
      expect(await store.readActiveBytecode('test-mod'), isNull);

      final src = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart',
      ).readAsStringSync();
      expect(src, contains('if (!identical(_records[moduleId], rec)) return null;'));
      expect(src, contains('if (!identical(_records[moduleId], fallbackRec)) return null;'));
    });
  });
}
